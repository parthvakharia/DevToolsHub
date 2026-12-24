import Foundation

extension FormatLanguage {
    /// Whether more than a few characters in a row are new. Typing and deleting don't do that.
    public static func isPaste(_ new: String, over old: String) -> Bool {
        let few = 4
        let added = new.utf8.count - old.utf8.count
        if added > few { return true }
        guard new.utf8.count > few else { return false }
        let same = zip(new.utf8, old.utf8).prefix { $0 == $1 }.count
        let sameAtEnd = zip(new.utf8.reversed(), old.utf8.reversed()).prefix { $0 == $1 }.count
        return new.utf8.count - same - sameAtEnd > few
    }

    /// Guesses the language from the start of some text. Returns nil unless it's fairly clear, so
    /// ordinary text doesn't change what the user chose.
    public static func detect(_ text: String) -> FormatLanguage? {
        let start = String(decoding: text.utf8.prefix(8000), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{feff}")))
        func has(_ pattern: String) -> Bool {
            start.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
        }

        if start.hasPrefix("<") {
            if has(#"^<\?xml"#) { return .xml }
            // The first real tag, after any comments.
            let comments = #"^(<!--[\s\S]*?-->\s*)*"#
            if has(comments + #"<(!doctype\s+html|html|head|body|div|span|p|h[1-6]|ul|ol|li|table|form|section|article|main|header|footer|nav|script|style|button|input|img|a|br|template)[\s/>]"#),
               !has(comments + #"<[^>]*\sxmlns(:\w+)?\s*=\s*["'](?!http://www\.w3\.org/1999/xhtml)"#) { return .html }
            return has(comments + #"<[!?\p{L}_]"#) ? .xml : nil
        }
        if has(#"^\{\s*("|\}|$)"#) || has(#"^\[\s*([\[{"\]]|-?\d|(true|false|null)\s*[,\]]|$)"#), !has(#"^\[\["?[\p{L}_]"#) { return .json }

        let css = #"[^{}<=;]*\{\s*(\}|[-\w]+\s*:[^{}]*[;}]|/\*|[^{};]*\{)"#
        if has(#"^(/\*[\s\S]*?\*/\s*)*(@(charset|import|media|font-face|keyframes|supports|layer|namespace|page)\b|[.#*:\w\[]"# + css + ")") { return .css }

        let lines = start.split(whereSeparator: \.isNewline)
            .filter { line in line.first { !$0.isWhitespace }.map { $0 != "#" } ?? false }
        guard let first = lines.first.map(String.init) else { return nil }
        func matches(_ line: String, _ pattern: String) -> Bool { line.range(of: pattern, options: .regularExpression) != nil }
        if matches(first, #"^\s*(\[\[?[^\[\]=]+\]\]?\s*(#.*)?$|["'\w.-]+(\s*\.\s*["'\w-]+)*\s*=\s*(["'\[{\d+-]|true\b|false\b|inf\b|nan\b))"#) { return .toml }
        if matches(first, #"^(---(\s|$)|%YAML)"#) { return .yaml }
        // One "word: text" line could be a sentence, so look for a second sign.
        let yaml = #"^\s*(- |-$|(- )?("[^"]*"|'[^']*'|[\w./-]+)\s*:(\s|$))"#
        if lines.count > 1, matches(first, yaml), lines.dropFirst().prefix(3).allSatisfy({ matches(String($0), yaml) }) { return .yaml }
        return nil
    }
}
