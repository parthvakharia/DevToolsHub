import Foundation

/// Changes the case of identifiers and works on lines of text.
public enum TextCase: String, CaseIterable, Sendable, Identifiable {
    case camel = "camelCase"
    case pascal = "PascalCase"
    case snake = "snake_case"
    case screamingSnake = "SCREAMING_SNAKE_CASE"
    case kebab = "kebab-case"
    case title = "Title Case"
    case sentence = "Sentence case"
    case lower = "lower case"
    case upper = "UPPER CASE"

    public var id: String { rawValue }

    /// Converts each line on its own, so a list of names stays a list. For identifier styles such as
    /// snake_case, one line with commas, semicolons, tabs or | is a list too.
    public func apply(_ text: String, split: TextSplit = .auto) -> String { run(text, split: split).text }

    public func run(_ text: String, split: TextSplit = .auto) -> TextResult {
        // Auto: lists only for identifier styles, so "hello, world" in Sentence case stays one sentence.
        let list = split == .auto && !isIdentifierStyle ? TextItems.lines(text) : TextItems.split(text, by: split, wordsAreItems: false)
        let output = list.join(list.items.map(convertLine))
        let count = list.count(list.items.count)
        return TextResult(text: output, summary: output == text ? "Already \(rawValue)" : "\(count) converted to \(rawValue)",
                          splitBy: list.splitBy)
    }

    var isIdentifierStyle: Bool { [.camel, .pascal, .snake, .screamingSnake, .kebab].contains(self) }

    private func convertLine(_ line: String) -> String {
        switch self {
        case .lower: return line.lowercased()
        case .upper: return line.uppercased()
        case .sentence:
            let lower = line.lowercased()
            guard let first = lower.firstIndex(where: { !$0.isWhitespace }), lower[first].isLetter else { return lower }
            return lower.replacingCharacters(in: first...first, with: lower[first].uppercased())
        default: break
        }
        let words = Self.words(line)
        guard !words.isEmpty else { return line }
        switch self {
        case .camel: return words[0].lowercased() + words.dropFirst().map(\.capitalized).joined()
        case .pascal: return words.map(\.capitalized).joined()
        case .snake: return words.map { $0.lowercased() }.joined(separator: "_")
        case .screamingSnake: return words.map { $0.uppercased() }.joined(separator: "_")
        case .kebab: return words.map { $0.lowercased() }.joined(separator: "-")
        case .title: return words.map(\.capitalized).joined(separator: " ")
        case .lower, .upper, .sentence: return line
        }
    }

    /// Splits "parseHTTPResponse_v2 value" into parse, HTTP, Response, v2, value.
    static func words(_ text: String) -> [String] {
        var words: [String] = []
        var current = ""
        let chars = Array(text)
        for (index, char) in chars.enumerated() {
            guard char.isLetter || char.isNumber else {
                if !current.isEmpty { words.append(current); current = "" }
                continue
            }
            if let last = current.last {
                let next = index + 1 < chars.count ? chars[index + 1] : nil
                let lowerToUpper = last.isLowercase && char.isUppercase
                let digitToLetter = last.isNumber && char.isLetter && char.isUppercase
                // The end of an acronym: the P in "HTTPResponse" starts "Response".
                let acronymEnd = last.isUppercase && char.isUppercase && (next?.isLowercase ?? false)
                if lowerToUpper || digitToLetter || acronymEnd {
                    words.append(current)
                    current = ""
                }
            }
            current.append(char)
        }
        if !current.isEmpty { words.append(current) }
        return words
    }
}

public enum LineAction: String, CaseIterable, Sendable, Identifiable {
    case sortAscending = "Sort A to Z"
    case sortDescending = "Sort Z to A"
    case reverse = "Reverse"
    case removeDuplicates = "Remove Duplicates"
    case removeEmpty = "Remove Empty"
    case trim = "Trim Spaces"
    case shuffle = "Shuffle"

    public var id: String { rawValue }

    /// Sorting ignores case unless told otherwise; finding duplicates doesn't.
    public var ignoresCaseByDefault: Bool { self == .sortAscending || self == .sortDescending }

    public func apply(_ text: String, split: TextSplit = .auto, ignoreCase: Bool? = nil) -> String {
        run(text, split: split, ignoreCase: ignoreCase).text
    }

    /// The new text, and a summary such as "3 items, 1 duplicate removed".
    public func run(_ text: String, split: TextSplit = .auto, ignoreCase: Bool? = nil) -> TextResult {
        let ignoreCase = ignoreCase ?? ignoresCaseByDefault
        // Trimming a sentence, or removing empty items from it, shouldn't touch the spaces between its words.
        var list = TextItems.split(text, by: split, wordsAreItems: self != .trim && self != .removeEmpty)
        // The line break at the end would leave an empty line.
        if self == .removeEmpty, list.splitBy == .lines { list.ending = "" }
        // "a , b" becomes "a, b". The space before | is usually wanted.
        if self == .trim, [.commas, .semicolons].contains(list.splitBy) {
            list.separator = list.separator.replacingOccurrences(of: "^ ", with: "", options: .regularExpression)
        }
        let items = list.items
        func key(_ item: String) -> String {
            ignoreCase ? item.folding(options: .caseInsensitive, locale: nil) : item
        }
        // Natural order, so item2 comes before item10.
        let options: String.CompareOptions = ignoreCase ? [.numeric, .caseInsensitive] : [.numeric]
        let result: [String] = switch self {
        case .sortAscending: items.sorted { $0.compare($1, options: options) == .orderedAscending }
        case .sortDescending: items.sorted { $0.compare($1, options: options) == .orderedDescending }
        case .reverse: items.reversed()
        case .removeDuplicates: { var seen = Set<String>(); return items.filter { seen.insert(key($0)).inserted } }()
        case .removeEmpty: items.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        case .trim: items.map { $0.trimmingCharacters(in: .whitespaces) }
        case .shuffle: items.shuffled()
        }
        let output = list.join(result)
        let count = list.count(result.count)
        let removed = items.count - result.count
        let summary: String = switch self {
        case .removeDuplicates: removed == 0 ? "\(count), no duplicates" : "\(count), \(removed) duplicate\(removed == 1 ? "" : "s") removed"
        case .removeEmpty: removed == 0 ? "\(count), none empty" : "\(count), \(removed) empty removed"
        case .sortAscending, .sortDescending: result == items ? "\(count), already in order" : "\(count) sorted"
        case .reverse: "\(count) reversed"
        case .shuffle: "\(count) shuffled"
        case .trim: output == text ? "\(count), nothing to trim" : "\(count) trimmed"
        }
        return TextResult(text: output, summary: summary, splitBy: list.splitBy)
    }
}

public struct TextResult: Equatable, Sendable {
    public let text: String
    public let summary: String
    /// What the text was split by, so Auto can say what it chose.
    public let splitBy: TextSplit
}

/// How text is split into the things to work on.
public enum TextSplit: String, CaseIterable, Sendable, Identifiable {
    case auto = "Auto"
    case lines = "Lines"
    case commas = "Commas"
    case semicolons = "Semicolons"
    case tabs = "Tabs"
    case pipes = "Pipes ( | )"
    case spaces = "Spaces"

    public var id: String { rawValue }

    var delimiter: String? {
        switch self {
        case .commas: ","
        case .semicolons: ";"
        case .tabs: "\t"
        case .pipes: "|"
        case .auto, .lines, .spaces: nil
        }
    }
}

/// Splits text into the things to work on: lines, or the items of a list.
public enum TextItems {
    public struct List: Equatable, Sendable {
        public let items: [String]
        /// Put back between items, such as "\n", ", " or ",".
        public var separator: String
        /// What the text was split by.
        public let splitBy: TextSplit
        /// The line break at the end of the text, if any. It isn't an item, and stays at the end.
        public var ending = ""

        public func join(_ items: [String]) -> String { items.joined(separator: separator) + ending }

        /// Such as "3 items", "1 line" or "5 words".
        public func count(_ number: Int) -> String {
            let noun = switch splitBy {
            case .lines, .auto: "line"
            case .spaces: "word"
            default: "item"
            }
            return "\(number.formatted()) \(noun)\(number == 1 ? "" : "s")"
        }
    }

    static let autoOrder: [TextSplit] = [.commas, .semicolons, .tabs, .pipes]

    static func lines(_ text: String) -> List {
        let (lines, separator) = TextLines.split(text)
        guard lines.count > 1, lines[lines.count - 1].isEmpty else {
            return List(items: lines, separator: separator, splitBy: .lines)
        }
        return List(items: lines.dropLast(), separator: separator, splitBy: .lines, ending: separator)
    }

    /// Auto uses lines when there are several. One line is split by the first of commas, semicolons,
    /// tabs or | that it has, or else by spaces when `wordsAreItems`.
    public static func split(_ text: String, by mode: TextSplit = .auto, wordsAreItems: Bool) -> List {
        switch mode {
        case .lines: return lines(text)
        case .spaces, .commas, .semicolons, .tabs, .pipes:
            let (lines, separator) = TextLines.split(text)
            let ending = lines.count > 1 && lines[lines.count - 1].isEmpty ? separator : ""
            return mode == .spaces ? words(text, ending: ending) : delimited(text, by: mode, ending: ending)
        case .auto: break
        }
        let (lines, lineSeparator) = TextLines.split(text)
        // Several lines, not counting an empty one at the end.
        if lines.count > 2 || (lines.count == 2 && !lines[1].isEmpty) { return self.lines(text) }
        let line = lines[0]
        let ending = lines.count == 2 ? lineSeparator : ""
        if let mode = autoOrder.first(where: { line.contains($0.delimiter!) }) {
            return delimited(line, by: mode, ending: ending)
        }
        if wordsAreItems, line.contains(" ") { return words(line, ending: ending) }
        return self.lines(text)
    }

    private static func delimited(_ text: String, by mode: TextSplit, ending: String) -> List {
        let delimiter = mode.delimiter ?? ","
        let parts = text.components(separatedBy: delimiter)
        // Keeps the spacing used: "a, b" stays "a, b" and "a,b" stays "a,b".
        let spacing = delimiter != "\t" && parts.count > 1
        let after = spacing && parts.dropFirst().allSatisfy { $0.isEmpty || $0.hasPrefix(" ") }
        let before = spacing && parts.dropLast().allSatisfy { $0.isEmpty || $0.hasSuffix(" ") }
        return List(items: parts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) },
                    separator: (before ? " " : "") + delimiter + (after ? " " : ""), splitBy: mode, ending: ending)
    }

    private static func words(_ text: String, ending: String) -> List {
        List(items: text.split(whereSeparator: \.isWhitespace).map(String.init), separator: " ", splitBy: .spaces, ending: ending)
    }
}

/// Splits text into lines and remembers how they ended, so Windows (CRLF) text stays CRLF.
enum TextLines {
    static func split(_ text: String) -> (lines: [String], separator: String) {
        // Swift treats \r\n as one Character, so split on scalars.
        let lines = text.split(omittingEmptySubsequences: false) { $0 == "\n" || $0 == "\r\n" || $0 == "\r" }.map(String.init)
        let separator = text.contains("\r\n") ? "\r\n" : !text.contains("\n") && text.contains("\r") ? "\r" : "\n"
        return (lines, separator)
    }
}

public struct TextStats: Equatable, Sendable {
    public let characters: Int
    public let words: Int
    public let lines: Int
    public let bytes: Int

    public init(_ text: String) {
        characters = text.count
        var words = 0
        text.enumerateSubstrings(in: text.startIndex..., options: [.byWords, .substringNotRequired]) { _, _, _, _ in words += 1 }
        self.words = words
        lines = text.isEmpty ? 0 : TextLines.split(text).lines.count
        bytes = text.utf8.count
    }
}
