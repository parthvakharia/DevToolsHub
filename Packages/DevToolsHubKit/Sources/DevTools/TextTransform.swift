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

    /// Converts each line on its own, so a list of names stays a list.
    public func apply(_ text: String) -> String {
        let (lines, separator) = TextLines.split(text)
        return lines.map(convertLine).joined(separator: separator)
    }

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
    case removeDuplicates = "Remove duplicates"
    case removeEmpty = "Remove empty lines"
    case trim = "Trim spaces"
    case shuffle = "Shuffle"

    public var id: String { rawValue }

    public func apply(_ text: String) -> String {
        let (lines, separator) = TextLines.split(text)
        let result: [String] = switch self {
        // Natural order, so item2 comes before item10.
        case .sortAscending: lines.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        case .sortDescending: lines.sorted { $0.localizedStandardCompare($1) == .orderedDescending }
        case .reverse: lines.reversed()
        case .removeDuplicates: { var seen = Set<String>(); return lines.filter { seen.insert($0).inserted } }()
        case .removeEmpty: lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        case .trim: lines.map { $0.trimmingCharacters(in: .whitespaces) }
        case .shuffle: lines.shuffled()
        }
        return result.joined(separator: separator)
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
