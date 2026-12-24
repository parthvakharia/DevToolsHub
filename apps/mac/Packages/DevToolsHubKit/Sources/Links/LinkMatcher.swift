import Foundation

/// What was going on when a link was clicked.
public struct LinkContext: Hashable, Sendable {
    public var sourceBundleID: String?
    public var sourceName: String?
    public var modifiers: LinkModifiers

    public init(sourceBundleID: String? = nil, sourceName: String? = nil, modifiers: LinkModifiers = []) {
        self.sourceBundleID = sourceBundleID
        self.sourceName = sourceName
        self.modifiers = modifiers
    }
}

extension LinkCondition {
    /// The domains in a `.domain` condition. People may paste whole links or separate them with commas.
    public var domains: [String] {
        value.components(separatedBy: CharacterSet(charactersIn: ", \n\t;"))
            .compactMap(LinkCondition.normalizedDomain)
    }

    static func normalizedDomain(_ text: String) -> String? {
        var text = text.trimmingCharacters(in: .whitespaces).lowercased()
        if let range = text.range(of: "://") { text = String(text[range.upperBound...]) }
        if let end = text.firstIndex(where: { "/?#:".contains($0) }) { text = String(text[..<end]) }
        for prefix in ["*.", "www."] where text.hasPrefix(prefix) { text.removeFirst(prefix.count) }
        return text.isEmpty ? nil : text
    }

    /// Why the condition can't work, or nil if it's fine.
    public var problem: String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        switch kind {
        case .modifiers:
            return LinkModifiers(rawValue: Int(value) ?? 0).isEmpty ? "Choose at least one key." : nil
        case .domain:
            return domains.isEmpty ? "Enter a domain, such as github.com." : nil
        case .regex:
            if trimmed.isEmpty { return "Enter a regular expression." }
            do { _ = try NSRegularExpression(pattern: value, options: .caseInsensitive) } catch {
                return "This isn’t a valid regular expression."
            }
            return nil
        case .script:
            return trimmed.isEmpty ? "Enter a JavaScript expression." : LinkScript.syntaxProblem(value)
        case .sourceApp:
            return trimmed.isEmpty ? "Choose an app." : nil
        case .contains, .startsWith, .wildcard:
            return trimmed.isEmpty ? "Enter some text to look for." : nil
        }
    }

    public func matches(_ url: URL, _ context: LinkContext, script: LinkScript) -> Bool {
        guard problem == nil else { return false }
        let link = url.absoluteString
        let needle = value.trimmingCharacters(in: .whitespacesAndNewlines)
        switch kind {
        case .domain:
            guard let host = url.host()?.lowercased() else { return false }
            return domains.contains { host == $0 || host.hasSuffix("." + $0) }
        case .contains:
            return link.range(of: needle, options: .caseInsensitive) != nil
        case .startsWith:
            // Without a scheme, "github.com/x" also matches "https://www.github.com/x".
            if needle.contains("://") { return link.range(of: needle, options: [.caseInsensitive, .anchored]) != nil }
            return [Self.withoutScheme(url), Self.withoutScheme(url, dropWWW: true)].contains {
                $0.range(of: needle, options: [.caseInsensitive, .anchored]) != nil
            }
        case .wildcard:
            return WildcardPattern(needle).matches(url)
        case .regex:
            let regex = try? NSRegularExpression(pattern: value, options: .caseInsensitive)
            return regex?.firstMatch(in: link, range: NSRange(link.startIndex..., in: link)) != nil
        case .sourceApp:
            return context.sourceBundleID?.caseInsensitiveCompare(needle) == .orderedSame
        case .modifiers:
            let wanted = LinkModifiers(rawValue: Int(value) ?? 0)
            return context.modifiers.isSuperset(of: wanted)
        case .script:
            return script.evaluate(value, url: url, context: context)
        }
    }

    static func withoutScheme(_ url: URL, dropWWW: Bool = false) -> String {
        var text = url.absoluteString
        if let range = text.range(of: "://") { text = String(text[range.upperBound...]) }
        if dropWWW, text.lowercased().hasPrefix("www.") { text.removeFirst(4) }
        return text
    }

    /// A short description, such as "github.com or gitlab.com".
    public var summary: String {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        switch kind {
        case .domain: return domains.joined(separator: ", ")
        case .contains: return "contains “\(text)”"
        case .startsWith: return "starts with \(text)"
        case .wildcard: return text
        case .regex: return "/\(text)/"
        case .sourceApp: return "from \(text)"
        case .modifiers: return "holding \(LinkModifiers(rawValue: Int(value) ?? 0).symbols)"
        case .script: return "JavaScript"
        }
    }
}

/// `*` matches any text. Without a scheme, the pattern is compared with the link minus its scheme,
/// and a leading `www.` is optional, so `github.com/*` covers `https://www.github.com/x`.
public struct WildcardPattern: Sendable {
    let pattern: String

    public init(_ pattern: String) { self.pattern = pattern }

    public func matches(_ url: URL) -> Bool {
        let parts = pattern.components(separatedBy: "*").map(NSRegularExpression.escapedPattern(for:))
        guard let regex = try? NSRegularExpression(
            pattern: "^" + parts.joined(separator: ".*") + "$", options: [.caseInsensitive, .dotMatchesLineSeparators])
        else { return false }
        let candidates = pattern.contains("://")
            ? [url.absoluteString]
            : [LinkCondition.withoutScheme(url), LinkCondition.withoutScheme(url, dropWWW: true)]
        return candidates.contains { regex.firstMatch(in: $0, range: NSRange($0.startIndex..., in: $0)) != nil }
    }
}
