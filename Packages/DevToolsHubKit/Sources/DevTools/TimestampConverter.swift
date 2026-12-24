import Foundation

/// Reads a moment in time from text and shows it in common formats.
public enum TimestampConverter {
    /// How a Unix number was read.
    public enum Unit: String, Sendable, CaseIterable {
        case seconds, milliseconds, microseconds, nanoseconds
    }

    public struct Parsed: Equatable, Sendable {
        public let date: Date
        /// Set when the input was a Unix number.
        public let unit: Unit?
    }

    public struct Row: Equatable, Sendable, Identifiable {
        public let label: String
        public let value: String
        public var id: String { label }
    }

    /// Accepts Unix time in seconds, milliseconds, microseconds or nanoseconds (picked by size),
    /// ISO 8601 with or without a time zone, RFC 2822 as in email headers, and "now".
    public static func parse(_ text: String, timeZone: TimeZone = .current, now: Date = Date()) -> Parsed? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if text.lowercased() == "now" { return Parsed(date: now, unit: nil) }
        if text.range(of: #"^-?[0-9]+(\.[0-9]+)?$"#, options: .regularExpression) != nil,
           let number = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")) {
            return parseUnix(number, wholeDigits: text.prefix { $0 != "." }.filter(\.isNumber).count)
        }
        if let date = parseISO(text, timeZone: timeZone) { return Parsed(date: date, unit: nil) }
        if let date = parseRFC2822(text) { return Parsed(date: date, unit: nil) }
        return nil
    }

    static func parseUnix(_ number: Decimal, wholeDigits whole: Int) -> Parsed? {
        // By the number of whole digits: 10 for seconds today, 13 for milliseconds and so on.
        let unit: Unit = whole <= 11 ? .seconds : whole <= 14 ? .milliseconds : whole <= 17 ? .microseconds : .nanoseconds
        let divisor: Decimal = switch unit {
        case .seconds: 1
        case .milliseconds: 1_000
        case .microseconds: 1_000_000
        case .nanoseconds: 1_000_000_000
        }
        let seconds = NSDecimalNumber(decimal: number / divisor).doubleValue
        // Year 1 to 9999, so formatting never fails.
        guard seconds.isFinite, seconds > -62_135_596_800, seconds < 253_402_300_800 else { return nil }
        return Parsed(date: Date(timeIntervalSince1970: seconds), unit: unit)
    }

    static func parseISO(_ text: String, timeZone: TimeZone) -> Date? {
        let normalized = text.replacingOccurrences(of: " ", with: "T", options: [], range: text.range(of: #"^\d{4}-\d{2}-\d{2} "#, options: .regularExpression))
        let withZone = ISO8601DateFormatter()
        for options: ISO8601DateFormatter.Options in [
            [.withInternetDateTime, .withFractionalSeconds], [.withInternetDateTime],
        ] {
            withZone.formatOptions = options
            if let date = withZone.date(from: normalized) { return date }
        }
        // With a zone but no seconds, such as 2024-01-01T10:00Z.
        if normalized.range(of: #"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(Z|[+-]\d{2}:?\d{2})$"#, options: .regularExpression) != nil {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd'T'HH:mmXXXXX"
            if let date = formatter.date(from: normalized) { return date }
        }
        // No zone given: the chosen time zone. DateFormatter is loose about separators, so check the shape first.
        guard normalized.range(of: #"^\d{4}-\d{2}-\d{2}(T\d{2}:\d{2}(:\d{2}(\.\d{3})?)?)?$"#, options: .regularExpression) != nil
        else { return nil }
        let local = DateFormatter()
        local.isLenient = false
        local.locale = Locale(identifier: "en_US_POSIX")
        local.timeZone = timeZone
        for format in ["yyyy-MM-dd'T'HH:mm:ss.SSS", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd"] {
            local.dateFormat = format
            if let date = local.date(from: normalized) { return date }
        }
        return nil
    }

    static func parseRFC2822(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        for format in ["EEE, d MMM yyyy HH:mm:ss Z", "d MMM yyyy HH:mm:ss Z", "EEE, d MMM yyyy HH:mm:ss zzz",
                       "EEE, d MMM yyyy HH:mm Z", "d MMM yyyy HH:mm Z"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: text) { return date }
        }
        return nil
    }

    /// The date in every format, with times shown in `timeZone`.
    public static func rows(for date: Date, timeZone: TimeZone, now: Date = Date(), locale: Locale = .current) -> [Row] {
        let seconds = date.timeIntervalSince1970
        let iso = ISO8601DateFormatter()
        iso.timeZone = timeZone
        iso.formatOptions = [.withInternetDateTime]
        let isoUTC = ISO8601DateFormatter()
        isoUTC.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let rfc = DateFormatter()
        rfc.locale = Locale(identifier: "en_US_POSIX")
        rfc.timeZone = timeZone
        rfc.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        let readable = DateFormatter()
        readable.locale = locale
        readable.timeZone = timeZone
        readable.dateStyle = .full
        readable.timeStyle = .long
        return [
            Row(label: "Unix seconds", value: Self.integer(seconds.rounded(.down))),
            Row(label: "Unix milliseconds", value: Self.integer((seconds * 1000).rounded(.down))),
            Row(label: "ISO 8601", value: iso.string(from: date)),
            Row(label: "ISO 8601 UTC", value: isoUTC.string(from: date)),
            Row(label: "RFC 2822", value: rfc.string(from: date)),
            Row(label: "Readable", value: readable.string(from: date)),
            Row(label: "Relative", value: relative(date, now: now, locale: locale)),
        ]
    }

    /// Such as "in 3 hours" or "2 days ago".
    public static func relative(_ date: Date, now: Date, locale: Locale = .current) -> String {
        if abs(date.timeIntervalSince(now)) < 1 { return "now" }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = locale
        formatter.unitsStyle = .full
        return formatter.localizedString(for: date, relativeTo: now)
    }

    private static func integer(_ value: Double) -> String {
        String(format: "%.0f", value)
    }
}
