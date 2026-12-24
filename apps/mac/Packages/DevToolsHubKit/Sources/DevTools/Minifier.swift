import Foundation

/// Careful minifying: removes only what can't change how the page looks or behaves.
enum Minifier {
    static func css(_ text: String) -> String {
        let source = Bytes(text.utf8)
        var output = Bytes()
        var index = 0
        var sawSpace = false
        var sawComment = false

        func isTight(_ byte: UInt8) -> Bool {
            byte == UInt8(ascii: "{") || byte == UInt8(ascii: "}")
                || byte == UInt8(ascii: ";") || byte == UInt8(ascii: ",")
        }
        /// Adds the separator the original had, if it matters.
        func separate(before next: UInt8) {
            defer { sawSpace = false; sawComment = false }
            guard let last = output.last, !isTight(last), !isTight(next) else { return }
            if sawSpace {
                if last != UInt8(ascii: ":") { output.append(0x20) }
            } else if sawComment {
                output.append(contentsOf: "/**/".utf8) // Stops a/**/b from becoming ab.
            }
        }
        func copy(to end: Int) {
            output.append(contentsOf: source[index..<min(end, source.count)])
            index = min(end, source.count)
        }

        while index < source.count {
            let byte = source[index]
            if byte.isSpace {
                sawSpace = true
                index += 1
            } else if source.has("/*", at: index) {
                let end = source.end(of: "*/", from: index + 2)
                if source.has("/*!", at: index) { // Licenses are marked this way.
                    separate(before: byte)
                    copy(to: end)
                } else {
                    sawComment = true
                    index = end
                }
            } else if byte.isQuote {
                separate(before: byte)
                var end = index + 1
                while end < source.count, source[end] != byte {
                    end += source[end] == UInt8(ascii: "\\") ? 2 : 1
                }
                copy(to: end + 1)
            } else if byte == UInt8(ascii: "\\") {
                separate(before: byte)
                copy(to: index + 2)
            } else {
                separate(before: byte)
                if byte == UInt8(ascii: "}"), output.last == UInt8(ascii: ";") { output.removeLast() }
                output.append(byte)
                index += 1
                // Unquoted addresses can contain ; , and //, so copy them as they are.
                if byte == UInt8(ascii: "("), String(decoding: output.suffix(4), as: UTF8.self).lowercased() == "url(" {
                    while index < source.count, source[index].isSpace { index += 1 }
                    if index < source.count, !source[index].isQuote {
                        var end = index
                        while end < source.count, source[end] != UInt8(ascii: ")") {
                            end += source[end] == UInt8(ascii: "\\") ? 2 : 1
                        }
                        copy(to: end)
                    }
                }
            }
        }
        return String(decoding: output, as: UTF8.self)
    }

    /// Spaces next to these tags never show. Others, even <li>, can be styled so that they do.
    private static let structuralTags: Set<String> = ["!doctype", "html", "head", "body", "title", "meta", "link", "base"]
    private static let verbatimTags: Set<String> = ["script", "style", "pre", "textarea"]

    static func html(_ text: String) -> String {
        let source = Bytes(text.utf8)
        var output = Bytes()
        var index = 0
        var sawSpace = false
        var atStructuralTag = true // The start of the page behaves like one.

        func flushSpace(nextIsStructural: Bool = false) {
            if sawSpace, !atStructuralTag, !nextIsStructural { output.append(0x20) }
            sawSpace = false
            atStructuralTag = nextIsStructural
        }

        while index < source.count {
            let byte = source[index]
            if source.has("<!--", at: index) {
                let end = source.end(of: "-->", from: index + 4)
                // Old Internet Explorer reads instructions from these.
                if source.has("<!--[if", at: index) || source.has("<!--<!", at: index) {
                    flushSpace()
                    output.append(contentsOf: source[index..<end])
                }
                index = end
            } else if byte == UInt8(ascii: "<"), index + 1 < source.count,
                      source[index + 1].isLetter || source[index + 1] == UInt8(ascii: "/") || source[index + 1] == UInt8(ascii: "!") {
                let isClosing = source[index + 1] == UInt8(ascii: "/")
                let name = source.tagName(at: index + (isClosing ? 2 : 1))
                let end = source.endOfTag(from: index)
                flushSpace(nextIsStructural: structuralTags.contains(name))
                output.append(contentsOf: source.tidyTag(index..<end))
                index = end
                if !isClosing, verbatimTags.contains(name) {
                    var close = index
                    while close < source.count,
                          !(source.has("</", at: close) && source.tagName(at: close + 2) == name) { close += 1 }
                    output.append(contentsOf: source[index..<close])
                    index = close
                }
            } else if byte.isSpace {
                sawSpace = true
                index += 1
            } else {
                flushSpace()
                output.append(byte)
                index += 1
            }
        }
        return String(decoding: output, as: UTF8.self)
    }
}
