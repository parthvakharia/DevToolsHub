import Foundation

/// Percent-encoding and a breakdown of a URL's parts.
public enum URLCoder {
    /// Characters left as they are, like JavaScript's encodeURIComponent.
    static let componentAllowed = CharacterSet(charactersIn:
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()")
    /// Also keeps the characters that give a whole URL its structure, like encodeURI.
    static let urlAllowed = componentAllowed.union(CharacterSet(charactersIn: ";,/?:@&=+$#[]"))

    public enum Mode: String, CaseIterable, Sendable {
        /// For one value, such as a query parameter. Encodes / ? & = and so on.
        case component = "Component"
        /// For a whole URL. Keeps / ? & = and existing % escapes.
        case fullURL = "Whole URL"
        /// HTML form style: spaces become +.
        case form = "Form"
    }

    public static func encode(_ text: String, mode: Mode) -> String {
        switch mode {
        case .component:
            return text.addingPercentEncoding(withAllowedCharacters: componentAllowed) ?? text
        case .fullURL:
            // Escapes that are already there stay as they are; any other % becomes %25.
            // Works on scalars, one pass, so long text stays quick.
            let scalars = Array(text.unicodeScalars)
            var output = ""
            var pending = String.UnicodeScalarView()
            func flush() {
                let piece = String(pending)
                output += piece.addingPercentEncoding(withAllowedCharacters: urlAllowed) ?? piece
                pending = String.UnicodeScalarView()
            }
            func isHex(_ scalar: Unicode.Scalar) -> Bool {
                ("0"..."9").contains(scalar) || ("a"..."f").contains(scalar) || ("A"..."F").contains(scalar)
            }
            var i = 0
            while i < scalars.count {
                if scalars[i] == "%", i + 2 < scalars.count, isHex(scalars[i + 1]), isHex(scalars[i + 2]) {
                    flush()
                    output.unicodeScalars.append(contentsOf: scalars[i...(i + 2)])
                    i += 3
                } else {
                    pending.append(scalars[i])
                    i += 1
                }
            }
            flush()
            return output
        case .form:
            let allowed = componentAllowed.union(CharacterSet(charactersIn: " ")).subtracting(CharacterSet(charactersIn: "!~*'()"))
            return (text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text).replacingOccurrences(of: " ", with: "+")
        }
    }

    public static func decode(_ text: String, mode: Mode) throws -> String {
        let source = mode == .form ? text.replacingOccurrences(of: "+", with: " ") : text
        guard let decoded = source.removingPercentEncoding else {
            throw ToolError("This has a % that isn’t followed by two hex digits, or the bytes aren’t valid UTF-8.")
        }
        return decoded
    }

    public struct Part: Equatable, Sendable, Identifiable {
        public let name: String
        public let value: String
        public var id: String { name }
    }

    public struct QueryItem: Equatable, Sendable, Identifiable {
        public let index: Int
        public let name: String
        /// Decoded. Nil when the item has no = at all.
        public let value: String?
        public var id: Int { index }
    }

    public struct Breakdown: Equatable, Sendable {
        public let parts: [Part]
        public let query: [QueryItem]
    }

    /// The parts of a URL, decoded. Nil if it isn't a URL with a scheme.
    public static func breakdown(_ text: String) -> Breakdown? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: text) ?? URLComponents(string: encode(text, mode: .fullURL)),
              let scheme = components.scheme, !scheme.isEmpty else { return nil }
        var parts = [Part(name: "Scheme", value: scheme)]
        if let user = components.user { parts.append(Part(name: "User", value: user)) }
        if components.password != nil { parts.append(Part(name: "Password", value: "••••••")) }
        if let host = components.host, !host.isEmpty { parts.append(Part(name: "Host", value: host)) }
        if let port = components.port { parts.append(Part(name: "Port", value: String(port))) }
        if !components.path.isEmpty { parts.append(Part(name: "Path", value: components.path)) }
        if let fragment = components.fragment { parts.append(Part(name: "Fragment", value: fragment)) }
        // Split by hand: URLComponents doesn't treat + as a space, and query values often use it.
        let query = (components.percentEncodedQuery ?? "")
            .split(separator: "&", omittingEmptySubsequences: true)
            .enumerated()
            .map { index, pair -> QueryItem in
                let pieces = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                let decode = { (piece: Substring) in
                    String(piece).replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? String(piece)
                }
                return QueryItem(index: index, name: decode(pieces[0]), value: pieces.count > 1 ? decode(pieces[1]) : nil)
            }
        return Breakdown(parts: parts, query: query)
    }
}
