import Foundation

/// Runs a regular expression against text and lists what it matched.
public struct RegexTester: Sendable, Equatable {
    public struct Options: OptionSet, Sendable, Hashable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let caseInsensitive = Options(rawValue: 1 << 0)
        /// ^ and $ match at each line.
        public static let multiline = Options(rawValue: 1 << 1)
        /// . also matches a line break.
        public static let dotAll = Options(rawValue: 1 << 2)
        /// Spaces and # comments in the pattern are ignored.
        public static let extended = Options(rawValue: 1 << 3)

        var foundation: NSRegularExpression.Options {
            var result: NSRegularExpression.Options = []
            if contains(.caseInsensitive) { result.insert(.caseInsensitive) }
            if contains(.multiline) { result.insert(.anchorsMatchLines) }
            if contains(.dotAll) { result.insert(.dotMatchesLineSeparators) }
            if contains(.extended) { result.insert(.allowCommentsAndWhitespace) }
            return result
        }
    }

    public struct Group: Equatable, Sendable, Identifiable {
        public let index: Int
        public let name: String?
        /// Nil when the group took no part in the match.
        public let value: String?
        public let range: Range<Int>?
        public var id: Int { index }
    }

    public struct Match: Equatable, Sendable, Identifiable {
        public let index: Int
        public let value: String
        /// In characters (UTF-16 offsets turned into Character offsets).
        public let range: Range<Int>
        public let groups: [Group]
        public var id: Int { index }
    }

    public struct Result: Equatable, Sendable {
        public let matches: [Match]
        /// True when there were more matches than the limit.
        public let truncated: Bool
        /// The text with every match replaced, when a template was given.
        public let replaced: String?
        /// UTF-16 ranges of each match, for highlighting.
        public let highlights: [NSRange]
    }

    public static let matchLimit = 1_000

    public var pattern: String
    public var options: Options

    public init(pattern: String, options: Options = []) {
        self.pattern = pattern
        self.options = options
    }

    public func compile() throws -> NSRegularExpression {
        do {
            return try NSRegularExpression(pattern: pattern, options: options.foundation)
        } catch {
            throw ToolError("This pattern isn’t valid. Check for an unclosed bracket or parenthesis, or a stray backslash.")
        }
    }

    /// The names of the named groups, in the order they appear in the pattern.
    public static func groupNames(in pattern: String) -> [String] {
        guard let finder = try? NSRegularExpression(pattern: #"(?<!\\)\(\?<([A-Za-z][A-Za-z0-9]*)>"#) else { return [] }
        let ns = pattern as NSString
        return finder.matches(in: pattern, range: NSRange(location: 0, length: ns.length)).map {
            ns.substring(with: $0.range(at: 1))
        }
    }

    /// Lists up to `limit` matches and replaces every match. Stops with an error after `timeLimit`,
    /// since some patterns can take practically forever on some text, or when `shouldStop` says so.
    public func run(
        on text: String, replacement: String? = nil, limit: Int = RegexTester.matchLimit,
        timeLimit: Duration = .seconds(3), shouldStop: @Sendable () -> Bool = { false }
    ) throws -> Result {
        let regex = try compile()
        let ns = text as NSString
        let whole = NSRange(location: 0, length: ns.length)
        let names = Self.groupNames(in: pattern)
        // Named groups are numbered with the others, in the order they open.
        var nameForIndex: [Int: String] = [:]
        for name in names {
            if let index = Self.namedGroupIndex(name, in: regex) { nameForIndex[index] = name }
        }
        let template = replacement.map { Self.template($0, names: names, regex: regex) }
        var replaced = template == nil ? nil : ""
        var copiedUpTo = 0
        var matches: [Match] = []
        var highlights: [NSRange] = []
        var truncated = false
        var timedOut = false
        var stopped = false
        let offsets = CharacterOffsets(text)
        let clock = ContinuousClock()
        let deadline = clock.now + timeLimit
        regex.enumerateMatches(in: text, options: .reportProgress, range: whole) { result, _, stop in
            if shouldStop() { stopped = true; stop.pointee = true; return }
            if clock.now > deadline { timedOut = true; stop.pointee = true; return }
            guard let result else { return }
            if let template {
                replaced? += ns.substring(with: NSRange(location: copiedUpTo, length: result.range.location - copiedUpTo))
                replaced? += regex.replacementString(for: result, in: text, offset: 0, template: template)
                copiedUpTo = result.range.location + result.range.length
            }
            guard matches.count < limit else {
                truncated = true
                if template == nil { stop.pointee = true }
                return
            }
            var groups: [Group] = []
            if result.numberOfRanges > 1 {
                for i in 1..<result.numberOfRanges {
                    let range = result.range(at: i)
                    let found = range.location != NSNotFound
                    groups.append(Group(
                        index: i,
                        name: nameForIndex[i],
                        value: found ? ns.substring(with: range) : nil,
                        range: found ? offsets.range(range) : nil
                    ))
                }
            }
            matches.append(Match(
                index: matches.count,
                value: ns.substring(with: result.range),
                range: offsets.range(result.range),
                groups: groups
            ))
            highlights.append(result.range)
        }
        if stopped { throw CancellationError() }
        if timedOut {
            throw ToolError("This pattern took too long on this text, probably from nested repeats like (a+)+. Try making it more specific.")
        }
        replaced? += ns.substring(from: copiedUpTo)
        return Result(matches: matches, truncated: truncated, replaced: replaced, highlights: highlights)
    }

    /// Lets the template use ${name} for named groups, as many regex tools do,
    /// by turning it into the group number NSRegularExpression understands.
    static func template(_ template: String, names: [String], regex: NSRegularExpression) -> String {
        guard !names.isEmpty, template.contains("${") else { return template }
        var output = template
        for name in names {
            guard let index = namedGroupIndex(name, in: regex) else { continue }
            // A digit right after would join the number, so ${y}0 must not become $10.
            var result = ""
            var rest = Substring(output)
            while let range = rest.range(of: "${\(name)}") {
                result += rest[..<range.lowerBound] + "$\(index)"
                rest = rest[range.upperBound...]
                if rest.first?.isASCII == true, rest.first?.isNumber == true { result += "\\" }
            }
            output = result + rest
        }
        return output
    }

    /// Group numbers count every unescaped ( that isn't (?: or a look-around.
    static func namedGroupIndex(_ name: String, in regex: NSRegularExpression) -> Int? {
        let pattern = Array(regex.pattern)
        var index = 0
        var i = 0
        var inClass = false
        while i < pattern.count {
            let char = pattern[i]
            // \Q…\E is quoted text, so a ( inside it isn't a group.
            if char == "\\", i + 1 < pattern.count, pattern[i + 1] == "Q" {
                i += 2
                while i < pattern.count, !(pattern[i] == "\\" && i + 1 < pattern.count && pattern[i + 1] == "E") { i += 1 }
                i += 2
                continue
            }
            if char == "\\" { i += 2; continue }
            if inClass { if char == "]" { inClass = false }; i += 1; continue }
            if char == "[" { inClass = true; i += 1; continue }
            if char == "(" {
                let next = i + 1 < pattern.count ? pattern[i + 1] : nil
                if next != "?" {
                    index += 1
                } else if i + 2 < pattern.count, pattern[i + 2] == "<", i + 3 < pattern.count,
                          pattern[i + 3] != "=", pattern[i + 3] != "!" {
                    index += 1
                    let start = i + 3
                    if let end = pattern[start...].firstIndex(of: ">"), String(pattern[start..<end]) == name {
                        return index
                    }
                } else if i + 2 < pattern.count, pattern[i + 2] == "P", i + 3 < pattern.count, pattern[i + 3] == "<" {
                    index += 1
                }
            }
            i += 1
        }
        return nil
    }
}

/// Turns UTF-16 ranges into Character offsets, so positions shown match what people count.
struct CharacterOffsets {
    private let utf16ToCharacter: [Int]

    init(_ text: String) {
        var table = [Int](repeating: 0, count: text.utf16.count + 1)
        var characterIndex = 0
        var utf16Index = 0
        for character in text {
            let width = character.utf16.count
            for k in 0..<width { table[utf16Index + k] = characterIndex }
            utf16Index += width
            characterIndex += 1
        }
        table[utf16Index] = characterIndex
        utf16ToCharacter = table
    }

    func range(_ range: NSRange) -> Range<Int> {
        let lower = utf16ToCharacter[min(range.location, utf16ToCharacter.count - 1)]
        let upper = utf16ToCharacter[min(range.location + range.length, utf16ToCharacter.count - 1)]
        return lower..<max(lower, upper)
    }
}
