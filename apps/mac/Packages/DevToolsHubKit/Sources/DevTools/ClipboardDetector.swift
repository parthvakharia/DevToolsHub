import Foundation

/// Recognizes what is on the clipboard, so it can be opened in the right tool.
public struct ClipboardDetection: Equatable, Sendable {
    public enum Kind: String, Sendable, CaseIterable {
        case jwt, json, url, encodedURL, timestamp, color, cron, base64
    }

    public let kind: Kind
    /// The tool that handles it, as in `Tool.id`.
    public let toolID: String
    /// Such as "JWT" or "Unix timestamp".
    public let title: String
    /// A short note on what it is, such as the date a timestamp stands for.
    public let detail: String
    /// The text to give the tool, trimmed.
    public let text: String
}

public enum ClipboardDetector {
    /// Bigger clipboards aren't checked, so opening the menu stays quick.
    public static let sizeLimit = 512 * 1024

    /// The best match first. Empty when it is ordinary text.
    public static func detect(_ raw: String, now: Date = Date()) -> [ClipboardDetection] {
        guard raw.utf8.count <= sizeLimit else { return [] }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return [] }
        let isOneWord = !text.contains(where: \.isWhitespace)
        var results: [ClipboardDetection] = []

        if isOneWord, text.split(separator: ".", omittingEmptySubsequences: false).count == 3,
           let token = try? JWT(text) {
            let detail = token.algorithmName.isEmpty ? "JSON Web Token" : "Signed with \(token.algorithmName)"
            results.append(.init(kind: .jwt, toolID: "jwt", title: "JWT", detail: detail, text: text))
        }

        if let json = jsonDetail(text) {
            results.append(.init(kind: .json, toolID: "formatter", title: "JSON", detail: json, text: text))
        }

        if isOneWord, let components = URLComponents(string: text), let scheme = components.scheme?.lowercased(),
           ["http", "https"].contains(scheme), let host = components.host, !host.isEmpty {
            let items = components.queryItems?.count ?? 0
            let detail = items == 0 ? host : "\(host), \(items) query parameter\(items == 1 ? "" : "s")"
            results.append(.init(kind: .url, toolID: "url", title: "URL", detail: detail, text: text))
        } else if text.range(of: #"%[0-9A-Fa-f]{2}"#, options: .regularExpression) != nil,
                  let decoded = text.removingPercentEncoding, decoded != text {
            results.append(.init(kind: .encodedURL, toolID: "url", title: "URL-encoded text",
                                 detail: String(decoded.prefix(60)), text: text))
        }

        if let date = timestamp(text, now: now) {
            let formatter = ISO8601DateFormatter()
            results.append(.init(kind: .timestamp, toolID: "timestamp", title: "Unix timestamp",
                                 detail: formatter.string(from: date), text: text))
        }

        if text.count <= 40, let color = ColorValue.parse(text), looksLikeColor(text) {
            results.append(.init(kind: .color, toolID: "color", title: "Color", detail: color.hex, text: text))
        }

        if text.count <= 120, text.range(of: #"[*/,@]"#, options: .regularExpression) != nil,
           let cron = try? CronExpression(text) {
            results.append(.init(kind: .cron, toolID: "cron", title: "Cron schedule", detail: cron.description, text: text))
        }

        if results.isEmpty, let decoded = base64Text(text) {
            results.append(.init(kind: .base64, toolID: "base64", title: "Base64",
                                 detail: String(decoded.prefix(60)), text: text))
        }
        return results
    }

    static func jsonDetail(_ text: String) -> String? {
        guard let first = text.first, first == "{" || first == "[",
              let value = try? JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed]) else { return nil }
        if let object = value as? [String: Any] { return "Object with \(object.count) key\(object.count == 1 ? "" : "s")" }
        if let array = value as? [Any] { return "Array of \(array.count) item\(array.count == 1 ? "" : "s")" }
        return nil
    }

    /// 10 digits (seconds) or 13 (milliseconds) within 10 years of now. Shorter or longer numbers,
    /// and times far away, are more often IDs or phone numbers than times.
    static func timestamp(_ text: String, now: Date) -> Date? {
        guard text.count == 10 || text.count == 13, text.allSatisfy(\.isASCII), text.allSatisfy(\.isNumber),
              let value = Double(text) else { return nil }
        let seconds = text.count == 13 ? value / 1000 : value
        let date = Date(timeIntervalSince1970: seconds)
        let tenYears: TimeInterval = 10 * 365.25 * 86_400
        guard abs(date.timeIntervalSince(now)) <= tenYears else { return nil }
        return date
    }

    /// rgb() and hsl() are clear on their own. Hex needs a #, and 6 or 8 digits; 3 or 4 only when they mix
    /// letters and numbers, so issue numbers like #123 and hashtags like #bad aren't colors.
    static func looksLikeColor(_ text: String) -> Bool {
        let lower = text.lowercased()
        if lower.hasPrefix("rgb") || lower.hasPrefix("hsl") { return true }
        guard lower.hasPrefix("#") else { return false }
        let digits = lower.dropFirst()
        switch digits.count {
        case 6, 8: return true
        case 3, 4: return digits.contains(where: \.isLetter) && digits.contains(where: \.isNumber)
        default: return false
        }
    }

    /// Text that is Base64 of readable UTF-8. At least 12 characters, so short words don't count.
    static func base64Text(_ text: String) -> String? {
        guard text.count >= 12, text.count <= 100_000,
              text.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "+/=-_".contains($0)) }),
              // Real Base64 of text nearly always mixes cases or has digits.
              text.contains(where: \.isUppercase) || text.contains(where: \.isNumber),
              let data = try? Base64Codec.decode(text),
              let decoded = String(data: data, encoding: .utf8), !decoded.isEmpty else { return nil }
        let printable = decoded.unicodeScalars.filter {
            !CharacterSet.controlCharacters.contains($0) || $0 == "\n" || $0 == "\t" || $0 == "\r"
        }.count
        guard Double(printable) / Double(decoded.unicodeScalars.count) >= 0.95 else { return nil }
        return decoded
    }
}
