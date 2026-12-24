import Foundation

/// A standard five-field cron schedule: minute, hour, day of month, month, day of week.
public struct CronExpression: Equatable, Sendable {
    public struct Field: Equatable, Sendable {
        public let values: Set<Int>
        /// True for "*" (or a step over the whole range like "*/1"), which matters for the day rule.
        public let isWildcard: Bool
        /// Starts with *, as in */2. Vixie cron treats these as * when combining the two day fields.
        public let startsWithStar: Bool
        let source: String
    }

    public let minute: Field
    public let hour: Field
    public let dayOfMonth: Field
    public let month: Field
    /// 0 is Sunday. 7 is accepted and read as Sunday.
    public let dayOfWeek: Field

    static let monthNames = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
    static let dayNames = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]

    static let shortcuts: [String: String] = [
        "@yearly": "0 0 1 1 *", "@annually": "0 0 1 1 *", "@monthly": "0 0 1 * *",
        "@weekly": "0 0 * * 0", "@daily": "0 0 * * *", "@midnight": "0 0 * * *", "@hourly": "0 * * * *",
    ]

    public init(_ text: String) throws {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let expanded = Self.shortcuts[text.lowercased()] { text = expanded }
        if text.lowercased() == "@reboot" {
            throw ToolError("@reboot runs once when the computer starts, so it has no next run times.")
        }
        let fields = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard fields.count == 5 else {
            if fields.count == 6 {
                throw ToolError("This has 6 fields. Standard cron uses 5: minute, hour, day of month, month and day of week. Remove the seconds or year field.")
            }
            throw ToolError("A cron expression needs 5 fields: minute, hour, day of month, month and day of week.")
        }
        minute = try Self.field(fields[0], name: "minute", range: 0...59, names: [])
        hour = try Self.field(fields[1], name: "hour", range: 0...23, names: [])
        dayOfMonth = try Self.field(fields[2], name: "day of month", range: 1...31, names: [])
        month = try Self.field(fields[3], name: "month", range: 1...12, names: Self.monthNames, namesStart: 1)
        let week = try Self.field(fields[4], name: "day of week", range: 0...7, names: Self.dayNames)
        dayOfWeek = Field(values: Set(week.values.map { $0 == 7 ? 0 : $0 }), isWildcard: week.isWildcard,
                          startsWithStar: week.startsWithStar, source: week.source)
    }

    static func field(_ text: String, name: String, range: ClosedRange<Int>, names: [String], namesStart: Int = 0) throws -> Field {
        let invalid = ToolError("The \(name) field “\(text)” isn’t valid. Use numbers \(range.lowerBound)–\(range.upperBound)\(names.isEmpty ? "" : " or names like \(names[0].uppercased())"), with * , - and /.")
        func number(_ token: Substring) throws -> Int {
            if let value = Int(token) {
                guard range.contains(value) else { throw invalid }
                return value
            }
            if let index = names.firstIndex(of: token.lowercased()) { return index + namesStart }
            throw invalid
        }
        var values = Set<Int>()
        var wildcard = false
        for part in text.split(separator: ",", omittingEmptySubsequences: false) {
            guard !part.isEmpty else { throw invalid }
            let pieces = part.split(separator: "/", omittingEmptySubsequences: false)
            guard pieces.count <= 2 else { throw invalid }
            var step = 1
            if pieces.count == 2 {
                guard let parsed = Int(pieces[1]), parsed > 0 else { throw invalid }
                step = parsed
            }
            let base = pieces[0]
            let lower: Int, upper: Int
            if base == "*" {
                lower = range.lowerBound
                // */n on the day of week runs over 0–6, so Sunday isn't counted twice.
                upper = range.upperBound == 7 ? 6 : range.upperBound
                if step == 1 { wildcard = true }
            } else if base.contains("-") {
                let ends = base.split(separator: "-", omittingEmptySubsequences: false)
                guard ends.count == 2 else { throw invalid }
                lower = try number(ends[0])
                upper = try number(ends[1])
                guard lower <= upper else {
                    throw ToolError("The \(name) range “\(base)” goes backwards. Write the smaller value first.")
                }
            } else {
                lower = try number(base)
                // "5/15" means from 5 to the end, every 15.
                upper = pieces.count == 2 ? (range.upperBound == 7 ? 6 : range.upperBound) : lower
            }
            values.formUnion(stride(from: lower, through: upper, by: step))
        }
        return Field(values: values, isWildcard: wildcard, startsWithStar: text.hasPrefix("*"), source: text)
    }

    /// Whether the schedule runs at this minute.
    public func matches(_ date: Date, calendar: Calendar) -> Bool {
        let parts = calendar.dateComponents([.minute, .hour, .day, .month, .weekday], from: date)
        guard let minuteValue = parts.minute, let hourValue = parts.hour, let day = parts.day,
              let monthValue = parts.month, let weekday = parts.weekday else { return false }
        return minute.values.contains(minuteValue) && hour.values.contains(hourValue)
            && month.values.contains(monthValue) && dayMatches(day: day, weekday: weekday - 1)
    }

    /// As in Vixie cron: when both day fields are restricted, a day matching either one counts.
    func dayMatches(day: Int, weekday: Int) -> Bool {
        let domMatch = dayOfMonth.values.contains(day)
        let dowMatch = dayOfWeek.values.contains(weekday)
        if dayOfMonth.startsWithStar || dayOfWeek.startsWithStar {
            return domMatch && dowMatch
        }
        return domMatch || dowMatch
    }

    /// The next times it runs, after `date`. Skips whole days and hours that can't match, and gives up
    /// after about eight years, so a schedule like February 30 returns no times instead of hanging.
    public func nextRuns(after date: Date, count: Int, calendar: Calendar) -> [Date] {
        var results: [Date] = []
        // When clocks go back an hour, the same time comes twice. Cron runs it once.
        var lastWallClock: DateComponents?
        guard var current = calendar.dateInterval(of: .minute, for: date)?.end else { return [] }
        let limit = calendar.date(byAdding: .year, value: 8, to: date) ?? date
        while results.count < count, current < limit {
            let parts = calendar.dateComponents([.minute, .hour, .day, .month, .weekday], from: current)
            guard let m = parts.month, let d = parts.day, let wd = parts.weekday, let h = parts.hour, let mi = parts.minute else { break }
            if !month.values.contains(m) || !dayMatches(day: d, weekday: wd - 1) {
                // Next day at midnight.
                guard let next = calendar.dateInterval(of: .day, for: current)?.end else { break }
                current = next
                continue
            }
            if !hour.values.contains(h) {
                guard let next = calendar.dateInterval(of: .hour, for: current)?.end else { break }
                current = next
                continue
            }
            if minute.values.contains(mi) {
                let wallClock = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: current)
                if wallClock != lastWallClock { results.append(current) }
                lastWallClock = wallClock
            }
            guard let next = calendar.date(byAdding: .minute, value: 1, to: current) else { break }
            current = next
        }
        return results
    }

    // MARK: - In words

    /// Such as "At 09:30, Monday through Friday".
    public var description: String {
        var sentence = timePhrase()
        if let days = dayPhrase() { sentence += ", " + days }
        if !month.isWildcard { sentence += ", in " + list(month.values.sorted().map { Self.monthTitle($0) }) }
        return sentence
    }

    private func timePhrase() -> String {
        let minutes = minute.values.sorted()
        let hours = hour.values.sorted()
        if minute.isWildcard && hour.isWildcard { return "Every minute" }
        if minute.isWildcard { return "Every minute during " + hourList(hours) }
        if hour.isWildcard {
            if let step = step(of: minute, in: 0...59) { return step == 1 ? "Every minute" : "Every \(step) minutes" }
            if minutes == [0] { return "Every hour, on the hour" }
            return "Every hour at " + list(minutes.map { "minute \($0)" })
        }
        if minutes.count == 1, let step = step(of: hour, in: 0...23), step > 1 {
            return minutes == [0] ? "Every \(step) hours, on the hour" : "Every \(step) hours at minute \(minutes[0])"
        }
        if minutes.count * hours.count <= 6 {
            let times = hours.flatMap { h in minutes.map { String(format: "%02d:%02d", h, $0) } }
            return "At " + list(times)
        }
        let minutePart = step(of: minute, in: 0...59).map { $0 == 1 ? "every minute" : "every \($0) minutes" }
            ?? "at " + list(minutes.map { "minute \($0)" })
        return minutePart.prefix(1).uppercased() + minutePart.dropFirst() + " during " + hourList(hours)
    }

    private func hourList(_ hours: [Int]) -> String {
        if let step = step(of: hour, in: 0...23), step > 1 { return "every \(step) hours" }
        if hours.count > 2, hours == Array(hours[0]...hours[hours.count - 1]) {
            return String(format: "hours %02d:00–%02d:59", hours[0], hours[hours.count - 1])
        }
        return list(hours.map { String(format: "the %02d:00 hour", $0) })
    }

    private func dayPhrase() -> String? {
        let weekdays = dayOfWeek.values.sorted()
        let weekdayText: String? = dayOfWeek.isWildcard ? nil : {
            if weekdays == [1, 2, 3, 4, 5] { return "Monday through Friday" }
            if weekdays == [0, 6] { return "on weekends" }
            if weekdays.count > 2, weekdays == Array(weekdays[0]...weekdays[weekdays.count - 1]) {
                return "\(Self.dayTitle(weekdays[0])) through \(Self.dayTitle(weekdays[weekdays.count - 1]))"
            }
            return "on " + list(weekdays.map(Self.dayTitle))
        }()
        let dayText: String? = dayOfMonth.isWildcard ? nil : {
            if let step = step(of: dayOfMonth, in: 1...31), step > 1 { return "every \(step) days of the month" }
            return "on day " + list(dayOfMonth.values.sorted().map(String.init)) + " of the month"
        }()
        switch (dayText, weekdayText) {
        case let (day?, week?):
            return "\(day) \(dayOfMonth.startsWithStar || dayOfWeek.startsWithStar ? "and" : "or") \(week)"
        case let (day?, nil): return day
        case let (nil, week?): return week
        case (nil, nil): return nil
        }
    }

    /// The step if the field is exactly "*/n" or "start/n" across its whole range.
    private func step(of field: Field, in range: ClosedRange<Int>) -> Int? {
        let values = field.values.sorted()
        guard values.count > 1, values.first == range.lowerBound else { return values.count == range.count ? 1 : nil }
        let gap = values[1] - values[0]
        guard gap > 0, Array(stride(from: range.lowerBound, through: range.upperBound, by: gap)) == values else { return nil }
        return gap
    }

    private func list(_ items: [String]) -> String {
        switch items.count {
        case 0: ""
        case 1: items[0]
        case 2: "\(items[0]) and \(items[1])"
        default: items.dropLast().joined(separator: ", ") + " and " + items[items.count - 1]
        }
    }

    static func dayTitle(_ day: Int) -> String {
        ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"][day % 7]
    }

    static func monthTitle(_ month: Int) -> String {
        ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"][month - 1]
    }
}
