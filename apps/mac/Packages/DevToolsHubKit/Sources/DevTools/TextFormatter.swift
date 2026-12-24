import Foundation

public enum FormatLanguage: String, CaseIterable, Sendable {
    case json, html, css, xml, yaml, toml

    public var title: String { rawValue.uppercased() }

    /// YAML and TOML depend on line breaks, so they convert to JSON instead of minifying.
    public var actions: [FormatAction] {
        switch self {
        case .json, .html, .css, .xml: [.format, .minify]
        case .yaml, .toml: [.format, .convertToJSON]
        }
    }
}

public enum FormatAction: String, CaseIterable, Sendable {
    case format = "Format"
    case minify = "Minify"
    case convertToJSON = "Convert to JSON"
}

public enum FormatIndent: String, CaseIterable, Sendable {
    case two = "2 spaces"
    case four = "4 spaces"
    case tab = "Tabs"

    var width: Int { self == .two ? 2 : 4 }
    var text: String { self == .tab ? "\t" : String(repeating: " ", count: width) }
}

public enum TextFormatter {
    private static let scriptLimit = 2_000_000

    public static func run(
        _ action: FormatAction, _ language: FormatLanguage, _ text: String, indent: FormatIndent = .two
    ) async throws -> String {
        switch (language, action) {
        case (.json, .minify): return try JSONText.minify(text)
        case (.json, _): return try JSONText.format(text, indent: indent.text)
        case (.xml, .minify): return try XMLText.minify(text)
        case (.xml, _): return try XMLText.format(text, indent: indent.text)
        case (.html, .minify): return Minifier.html(text)
        case (.css, .minify):
            _ = try await script("format", language, text, indent) // Reports mistakes before minifying.
            return Minifier.css(text)
        case (_, .convertToJSON):
            return try JSONText.format(try await script("toJSON", language, text, indent), indent: indent.text)
        default: return try await script("format", language, text, indent)
        }
    }

    private static func script(
        _ action: String, _ language: FormatLanguage, _ text: String, _ indent: FormatIndent
    ) async throws -> String {
        guard text.utf8.count <= scriptLimit else {
            throw ToolError("This is too long. The limit for \(language.title) is 2 MB.")
        }
        return try await ScriptFormatter.shared.run(action, language, text, indent)
    }
}
