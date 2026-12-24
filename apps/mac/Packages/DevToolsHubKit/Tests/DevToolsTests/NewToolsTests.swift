import Foundation
import Testing
@testable import DevTools

private let utc = TimeZone(identifier: "UTC")!
private var utcCalendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = utc
    return calendar
}
private func utcDate(_ text: String) -> Date {
    let formatter = ISO8601DateFormatter()
    return formatter.date(from: text)!
}

// MARK: - Timestamp

@Suite struct TimestampTests {
    @Test func readsUnixUnitsBySize() throws {
        let expected = utcDate("2023-11-14T22:13:20Z")
        for (text, unit) in [("1700000000", TimestampConverter.Unit.seconds), ("1700000000000", .milliseconds),
                             ("1700000000000000", .microseconds), ("1700000000000000000", .nanoseconds)] {
            let parsed = try #require(TimestampConverter.parse(text))
            #expect(parsed.date == expected, "\(text)")
            #expect(parsed.unit == unit, "\(text)")
        }
    }

    @Test func readsFractionsNegativesAndZero() throws {
        #expect(TimestampConverter.parse("1700000000.5")?.date.timeIntervalSince1970 == 1_700_000_000.5)
        #expect(TimestampConverter.parse("1700000000123.5")?.unit == .milliseconds)
        #expect(TimestampConverter.parse("0")?.date == Date(timeIntervalSince1970: 0))
        #expect(TimestampConverter.parse("-86400")?.date == Date(timeIntervalSince1970: -86400))
        #expect(TimestampConverter.parse("  1700000000\n")?.unit == .seconds)
    }

    @Test func rejectsJunkAndOutOfRange() {
        for text in ["", "   ", "abc", "1-2", "12abc", "1.2.3", "--1", "99999999999999999999999999", "2024-13-45"] {
            #expect(TimestampConverter.parse(text) == nil, "\(text)")
        }
    }

    @Test func readsISOAndRFC2822() throws {
        #expect(TimestampConverter.parse("2023-11-14T22:13:20Z")?.date == utcDate("2023-11-14T22:13:20Z"))
        #expect(TimestampConverter.parse("2023-11-14T23:13:20+01:00")?.date == utcDate("2023-11-14T22:13:20Z"))
        let fractional = try #require(TimestampConverter.parse("2023-11-14T22:13:20.250Z"))
        #expect(abs(fractional.date.timeIntervalSince1970 - 1_700_000_000.25) < 0.001)
        // No zone: read in the chosen zone.
        let tokyo = TimeZone(identifier: "Asia/Tokyo")!
        #expect(TimestampConverter.parse("2023-11-15 07:13:20", timeZone: tokyo)?.date == utcDate("2023-11-14T22:13:20Z"))
        #expect(TimestampConverter.parse("2023-11-14", timeZone: utc)?.date == utcDate("2023-11-14T00:00:00Z"))
        #expect(TimestampConverter.parse("Tue, 14 Nov 2023 22:13:20 +0000")?.date == utcDate("2023-11-14T22:13:20Z"))
    }

    @Test func readsTimesWithoutSeconds() {
        #expect(TimestampConverter.parse("2024-01-01T10:00Z")?.date == utcDate("2024-01-01T10:00:00Z"))
        #expect(TimestampConverter.parse("2024-01-01T15:30+05:30")?.date == utcDate("2024-01-01T10:00:00Z"))
        #expect(TimestampConverter.parse("Mon, 1 Jan 2024 10:00 +0000")?.date == utcDate("2024-01-01T10:00:00Z"))
    }

    @Test func nowUsesTheGivenClock() {
        let now = Date(timeIntervalSince1970: 42)
        #expect(TimestampConverter.parse("NOW", now: now)?.date == now)
    }

    @Test func rowsShowTheChosenZone() {
        let date = utcDate("2023-11-14T22:13:20Z")
        let rows = TimestampConverter.rows(for: date, timeZone: TimeZone(identifier: "Asia/Kolkata")!, now: date,
                                           locale: Locale(identifier: "en_US_POSIX"))
        let values = Dictionary(uniqueKeysWithValues: rows.map { ($0.label, $0.value) })
        #expect(values["Unix seconds"] == "1700000000")
        #expect(values["Unix milliseconds"] == "1700000000000")
        #expect(values["ISO 8601"] == "2023-11-15T03:43:20+05:30")
        #expect(values["ISO 8601 UTC"] == "2023-11-14T22:13:20.000Z")
        #expect(values["RFC 2822"] == "Wed, 15 Nov 2023 03:43:20 +0530")
        #expect(values["Relative"] == "now")
    }

    @Test func negativeFractionalSecondsRoundDown() {
        let rows = TimestampConverter.rows(for: Date(timeIntervalSince1970: -0.5), timeZone: utc)
        #expect(rows.first { $0.label == "Unix seconds" }?.value == "-1")
    }

    @Test func relativeTime() {
        let now = utcDate("2024-01-01T00:00:00Z")
        let english = Locale(identifier: "en_US")
        #expect(TimestampConverter.relative(now.addingTimeInterval(3 * 3600), now: now, locale: english) == "in 3 hours")
        #expect(TimestampConverter.relative(now.addingTimeInterval(-2 * 86400), now: now, locale: english) == "2 days ago")
    }
}

// MARK: - Hash

@Suite struct HashTests {
    let abc = Data("abc".utf8)

    @Test func knownDigests() {
        let expected: [HashAlgorithm: String] = [
            .md5: "900150983cd24fb0d6963f7d28e17f72",
            .sha1: "a9993e364706816aba3e25717850c26c9cd0d89d",
            .sha256: "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
            .sha384: "cb00753f45a35e8bb5a03d699ac65007272c32ab0eded1631a8b605a43ff5bed8086072ba1e7cc2358baeca134c825a7",
            .sha512: "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f",
        ]
        for algorithm in HashAlgorithm.allCases {
            let hex = HashCalculator.hex(HashCalculator.digest(abc, algorithm))
            #expect(hex == expected[algorithm], "\(algorithm)")
            #expect(hex.count == algorithm.hexLength)
        }
        #expect(HashCalculator.hex(HashCalculator.digest(Data(), .md5)) == "d41d8cd98f00b204e9800998ecf8427e")
    }

    @Test func knownHMACs() {
        let message = Data("The quick brown fox jumps over the lazy dog".utf8)
        let key = Data("key".utf8)
        #expect(HashCalculator.hex(HashCalculator.hmac(message, key: key, .sha256))
            == "f7bc83f430538424b13298e6aa6fb143ef4d59a14946175997479dbc2d1a3cd8")
        #expect(HashCalculator.hex(HashCalculator.hmac(message, key: key, .md5)) == "80070713463e7749b90c2dc24911e275")
        #expect(HashCalculator.hex(HashCalculator.hmac(message, key: key, .sha1)) == "de7c9b85b8b78aa6bc8a7a36f70a90701c9db4d9")
    }

    @Test func fileHashingMatchesInMemory() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hash-\(UUID().uuidString).bin")
        // Bigger than one read, so pieces are joined correctly.
        var data = Data(count: (1 << 20) * 2 + 123)
        for i in data.indices { data[i] = UInt8(i % 251) }
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let results = try HashCalculator.digests(ofFile: url, HashAlgorithm.allCases)
        for algorithm in HashAlgorithm.allCases {
            #expect(results[algorithm] == HashCalculator.digest(data, algorithm), "\(algorithm)")
        }
        let empty = FileManager.default.temporaryDirectory.appendingPathComponent("empty-\(UUID().uuidString)")
        try Data().write(to: empty)
        defer { try? FileManager.default.removeItem(at: empty) }
        #expect(try HashCalculator.digests(ofFile: empty, [.md5])[.md5].map { HashCalculator.hex($0) } == "d41d8cd98f00b204e9800998ecf8427e")
    }

    @Test func missingFileThrows() {
        #expect(throws: (any Error).self) {
            try HashCalculator.digests(ofFile: URL(fileURLWithPath: "/no/such/file"), [.sha256])
        }
    }

    @Test func findsChecksumsInPastedText() {
        let sha = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        #expect(HashCalculator.expectedChecksum(in: "\(sha)  ubuntu.iso") == sha)
        #expect(HashCalculator.expectedChecksum(in: "\(sha) *ubuntu.iso") == sha)
        #expect(HashCalculator.expectedChecksum(in: "SHA256 (ubuntu.iso) = \(sha.uppercased())") == sha)
        #expect(HashCalculator.expectedChecksum(in: "  \(sha)\n") == sha)
        #expect(HashCalculator.expectedChecksum(in: "not a hash") == nil)
        #expect(HashCalculator.expectedChecksum(in: "abc123") == nil)
    }

    @Test func picksTheLineForTheExactFile() {
        let list = """
        1111111111111111111111111111111111111111111111111111111111111111  myapp.dmg
        2222222222222222222222222222222222222222222222222222222222222222  app.dmg.zip
        3333333333333333333333333333333333333333333333333333333333333333 *app.dmg
        """
        #expect(HashCalculator.checksumLine(for: "app.dmg", in: list)?.hasPrefix("3333") == true)
        let bsd = "SHA256 (other.iso) = aaaa\nSHA256 (app (1).dmg) = bbbb"
        #expect(HashCalculator.checksumLine(for: "app (1).dmg", in: bsd)?.hasSuffix("bbbb") == true)
        #expect(HashCalculator.checksumLine(for: "app.dmg", in: "cccc  ./dist/app.dmg")?.hasPrefix("cccc") == true)
        #expect(HashCalculator.checksumLine(for: "missing.dmg", in: list) == nil)
    }

    @Test func matchesAnyAlgorithmIgnoringCase() {
        let results = Dictionary(uniqueKeysWithValues: HashAlgorithm.allCases.map { ($0, HashCalculator.digest(abc, $0)) })
        #expect(HashCalculator.match("A9993E364706816ABA3E25717850C26C9CD0D89D", in: results) == .sha1)
        #expect(HashCalculator.match("deadbeef", in: results) == nil)
    }
}

// MARK: - URL

@Suite struct URLCoderTests {
    @Test func encodesLikeJavaScript() {
        #expect(URLCoder.encode("a b&c=d/é?", mode: .component) == "a%20b%26c%3Dd%2F%C3%A9%3F")
        #expect(URLCoder.encode("-_.!~*'()", mode: .component) == "-_.!~*'()")
        #expect(URLCoder.encode("https://x.com/a b?q=1&r=é#top", mode: .fullURL) == "https://x.com/a%20b?q=1&r=%C3%A9#top")
        #expect(URLCoder.encode("a b+c*", mode: .form) == "a+b%2Bc%2A")
        #expect(URLCoder.encode("https://x.com/a%20b?p=100%", mode: .fullURL) == "https://x.com/a%20b?p=100%25")
        #expect(URLCoder.encode("%zz%4", mode: .fullURL) == "%25zz%254")
        #expect(URLCoder.encode("👍", mode: .component) == "%F0%9F%91%8D")
        #expect(URLCoder.encode("", mode: .component) == "")
    }

    @Test func decodes() throws {
        #expect(try URLCoder.decode("a%20b%26c", mode: .component) == "a b&c")
        #expect(try URLCoder.decode("a+b%2Bc", mode: .form) == "a b+c")
        // + is only a space in form mode.
        #expect(try URLCoder.decode("a+b", mode: .component) == "a+b")
        #expect(try URLCoder.decode("%F0%9F%91%8D", mode: .component) == "👍")
        #expect(throws: ToolError.self) { try URLCoder.decode("100%", mode: .component) }
        #expect(throws: ToolError.self) { try URLCoder.decode("%FF", mode: .component) }
    }

    @Test func wholeURLEncodingIsFastOnLongText() {
        let text = String(repeating: "%E2%9C%93 a", count: 40_000)
        let start = ContinuousClock.now
        let encoded = URLCoder.encode(text, mode: .fullURL)
        #expect(ContinuousClock.now - start < .seconds(2))
        #expect(encoded.hasPrefix("%E2%9C%93%20a"))
        #expect(URLCoder.encode("%E2%9C", mode: .fullURL) == "%E2%9C")
        #expect(URLCoder.encode("a%", mode: .fullURL) == "a%25")
        #expect(URLCoder.encode("%é1", mode: .fullURL) == "%25%C3%A91")
    }

    @Test func roundTrips() throws {
        // Whole URL mode keeps escapes that are already there, so a literal "%41" can't round-trip; leave it out.
        let samples = ["hello world", "a&b=c/d?e#f", "ünïcödé 日本 👍", "100% sure", "+ plus +", "line\nbreak", "%", "50%%"]
        for mode in URLCoder.Mode.allCases {
            for sample in samples {
                #expect(try URLCoder.decode(URLCoder.encode(sample, mode: mode), mode: mode) == sample, "\(mode) \(sample)")
            }
        }
    }

    @Test func breaksDownAURL() throws {
        let breakdown = try #require(URLCoder.breakdown("https://user:pw@example.com:8080/p/a%20b?x=1&y=a+b%20c&flag&empty=#frag"))
        let parts = Dictionary(uniqueKeysWithValues: breakdown.parts.map { ($0.name, $0.value) })
        #expect(parts["Scheme"] == "https")
        #expect(parts["User"] == "user")
        #expect(parts["Password"] == "••••••")
        #expect(parts["Host"] == "example.com")
        #expect(parts["Port"] == "8080")
        #expect(parts["Path"] == "/p/a b")
        #expect(parts["Fragment"] == "frag")
        #expect(breakdown.query.map(\.name) == ["x", "y", "flag", "empty"])
        #expect(breakdown.query.map(\.value) == ["1", "a b c", nil, ""])
    }

    @Test func breakdownNeedsAScheme() {
        #expect(URLCoder.breakdown("just some text") == nil)
        #expect(URLCoder.breakdown("") == nil)
        #expect(URLCoder.breakdown("example.com/path") == nil)
        #expect(URLCoder.breakdown("mailto:someone@example.com")?.parts.first?.value == "mailto")
    }

    @Test func breakdownKeepsRepeatedKeys() throws {
        let breakdown = try #require(URLCoder.breakdown("http://localhost:3000/?id=1&id=2"))
        #expect(breakdown.query.map(\.value) == ["1", "2"])
        #expect(Set(breakdown.query.map(\.id)).count == 2)
    }
}

// MARK: - Text

@Suite struct TextTransformTests {
    @Test func splitsWords() {
        #expect(TextCase.words("parseHTTPResponse_v2 value") == ["parse", "HTTP", "Response", "v2", "value"])
        #expect(TextCase.words("XMLParser") == ["XML", "Parser"])
        #expect(TextCase.words("kebab-case-name") == ["kebab", "case", "name"])
        #expect(TextCase.words("SCREAMING_SNAKE") == ["SCREAMING", "SNAKE"])
        #expect(TextCase.words("version2Beta") == ["version2", "Beta"])
        #expect(TextCase.words("  ") == [])
    }

    @Test func convertsCases() {
        let input = "user account ID"
        #expect(TextCase.camel.apply(input) == "userAccountId")
        #expect(TextCase.pascal.apply(input) == "UserAccountId")
        #expect(TextCase.snake.apply(input) == "user_account_id")
        #expect(TextCase.screamingSnake.apply(input) == "USER_ACCOUNT_ID")
        #expect(TextCase.kebab.apply(input) == "user-account-id")
        #expect(TextCase.title.apply("userAccountId") == "User Account Id")
        #expect(TextCase.sentence.apply("HELLO World. again") == "Hello world. again")
        #expect(TextCase.sentence.apply("  42 apples") == "  42 apples")
        #expect(TextCase.sentence.apply("  hello") == "  Hello")
        #expect(TextCase.lower.apply("ÄBC") == "äbc")
        #expect(TextCase.upper.apply("straße") == "STRASSE")
    }

    @Test func convertsEachLineAndKeepsEmptyLines() {
        #expect(TextCase.snake.apply("firstName\n\nlastName") == "first_name\n\nlast_name")
        #expect(TextCase.camel.apply("---") == "---")
        #expect(TextCase.camel.apply("") == "")
    }

    @Test func lineActions() {
        #expect(LineAction.sortAscending.apply("item10\nitem2\nItem1") == "Item1\nitem2\nitem10")
        #expect(LineAction.sortDescending.apply("a\nc\nb") == "c\nb\na")
        #expect(LineAction.reverse.apply("1\n2\n3") == "3\n2\n1")
        #expect(LineAction.removeDuplicates.apply("b\na\nb\na\nc") == "b\na\nc")
        #expect(LineAction.removeEmpty.apply("a\n\n  \nb\n") == "a\nb")
        #expect(LineAction.trim.apply("  a  \n\tb") == "a\nb")
        let shuffled = LineAction.shuffle.apply("1\n2\n3\n4")
        #expect(shuffled.split(separator: "\n").sorted() == ["1", "2", "3", "4"])
        #expect(LineAction.sortAscending.apply("") == "")
    }

    @Test func keepsWindowsLineEndings() {
        #expect(LineAction.removeDuplicates.apply("a\r\nb\r\na") == "a\r\nb")
        #expect(LineAction.removeEmpty.apply("a\r\n\r\nb") == "a\r\nb")
        #expect(LineAction.sortAscending.apply("b\r\na") == "a\r\nb")
        #expect(TextCase.snake.apply("firstName\r\nlastName") == "first_name\r\nlast_name")
        #expect(LineAction.reverse.apply("1\r2") == "2\r1")
        #expect(TextStats("a\r\nb").lines == 2)
    }

    @Test func oneLineListsAreSplitIntoItems() {
        #expect(LineAction.removeDuplicates.apply("Fgd,gef,egd,Fgd") == "Fgd,gef,egd")
        #expect(LineAction.sortAscending.apply("b, a, c") == "a, b, c")
        #expect(LineAction.sortAscending.apply("b;a;c\n") == "a;b;c\n")
        #expect(LineAction.removeEmpty.apply("a,,b, ,c") == "a,b,c")
        #expect(LineAction.reverse.apply("1\t2\t3") == "3\t2\t1")
        #expect(LineAction.sortAscending.apply("x | y | a") == "a | x | y")
        #expect(LineAction.removeDuplicates.apply("go go gadget go") == "go gadget")
        #expect(LineAction.sortAscending.apply("single") == "single")
        // Several lines are still lines, even when they have commas.
        #expect(LineAction.sortAscending.apply("b,1\na,2") == "a,2\nb,1")
    }

    @Test func identifierCasesWorkOnListItems() {
        #expect(TextCase.snake.apply("first name, last name") == "first_name, last_name")
        #expect(TextCase.camel.apply("user id,created at") == "userId,createdAt")
        #expect(TextCase.sentence.apply("hello, world") == "Hello, world")
        #expect(TextCase.upper.apply("a, b") == "A, B")
    }

    @Test func summariesSayWhatHappened() {
        #expect(LineAction.removeDuplicates.run("Fgd,gef,egd,Fgd").summary == "3 items, 1 duplicate removed")
        #expect(LineAction.removeDuplicates.run("a,b").summary == "2 items, no duplicates")
        #expect(LineAction.sortAscending.run("a\nb").summary == "2 lines, already in order")
        #expect(LineAction.removeEmpty.run("a,,b").summary == "2 items, 1 empty removed")
        #expect(LineAction.reverse.run("a b c").summary == "3 words reversed")
        #expect(TextCase.snake.run("a_b").summary == "Already snake_case")
        #expect(TextCase.camel.run("a b, c d").summary == "2 items converted to camelCase")
        #expect(LineAction.removeDuplicates.run("x,y").splitBy == .commas)
        #expect(LineAction.removeDuplicates.run("x\ny").splitBy == .lines)
    }

    @Test func chosenSplitAndIgnoreCase() {
        #expect(LineAction.removeDuplicates.apply("Apple,apple,APPLE") == "Apple,apple,APPLE")
        #expect(LineAction.removeDuplicates.apply("Apple,apple,APPLE", ignoreCase: true) == "Apple")
        #expect(LineAction.sortAscending.apply("b,B,a,A", ignoreCase: false) == "A,B,a,b")
        // Splitting by commas across lines.
        #expect(LineAction.sortAscending.apply("c,\nb,a", split: .commas) == "a,b,c")
        // Splitting by spaces even when there are commas.
        #expect(LineAction.sortAscending.apply("b, a", split: .spaces) == "a b,")
        // Lines even for a one-line list.
        #expect(LineAction.sortAscending.apply("b,a", split: .lines) == "b,a")
        #expect(TextCase.snake.apply("hello world, again", split: .lines) == "hello_world_again")
        #expect(LineAction.sortAscending.apply("b|a", split: .pipes) == "a|b")
        #expect(LineAction.removeDuplicates.apply("a;a;b", split: .semicolons) == "a;b")
    }

    @Test func ignoringCaseKeepsAccents() {
        #expect(LineAction.removeDuplicates.apply("resume, résumé, Resume", ignoreCase: true) == "resume, résumé")
    }

    @Test func lineBreakAtTheEndIsNotALine() {
        #expect(LineAction.sortAscending.apply("b\na\n") == "a\nb\n")
        #expect(LineAction.reverse.apply("1\r\n2\r\n") == "2\r\n1\r\n")
        #expect(LineAction.removeDuplicates.run("a\na\n").summary == "1 line, 1 duplicate removed")
        #expect(TextCase.snake.run("firstName\nlastName\n").summary == "2 lines converted to snake_case")
        #expect(LineAction.sortAscending.apply("b,a\n", split: .commas) == "a,b\n")
        // Empty lines before the end are still lines.
        #expect(LineAction.reverse.apply("a\n\n\n") == "\n\na\n")
        #expect(LineAction.reverse.apply("\n") == "\n")
    }

    @Test func trimmingLeavesSentencesAlone() {
        #expect(LineAction.trim.apply("  hello   big world ") == "hello   big world")
        #expect(LineAction.removeEmpty.apply("hello  world") == "hello  world")
        #expect(LineAction.trim.apply(" a , b , c ") == "a, b, c")
        #expect(LineAction.trim.apply("a | b") == "a | b")
        #expect(LineAction.trim.run("a, b").summary == "2 items, nothing to trim")
    }

    @Test func sortSummaryIgnoresTidiedSpaces() {
        #expect(LineAction.sortAscending.run("a,  b").summary == "2 items, already in order")
    }

    @Test func stats() {
        let stats = TextStats("Hello world\nfoo")
        #expect([stats.characters, stats.words, stats.lines, stats.bytes] as [Int] == [15, 3, 2, 15])
        let empty = TextStats("")
        #expect([empty.characters, empty.words, empty.lines, empty.bytes] as [Int] == [0, 0, 0, 0])
        let emoji = TextStats("👍🏽 héllo")
        #expect(emoji.characters == 7)
        #expect(emoji.bytes == "👍🏽 héllo".utf8.count)
        #expect(emoji.words == 1)
        #expect(TextStats("a\n").lines == 2)
    }
}

// MARK: - Regex

@Suite struct RegexTesterTests {
    @Test func matchesWithNamedAndNumberedGroups() throws {
        let tester = RegexTester(pattern: #"(?<year>\d{4})-(\d{2})"#)
        let result = try tester.run(on: "2024-01 and 1999-12", replacement: "${year}/$2")
        #expect(result.matches.map(\.value) == ["2024-01", "1999-12"])
        #expect(result.matches[0].range == 0..<7)
        #expect(result.matches[1].range == 12..<19)
        #expect(result.matches[0].groups.map(\.name) == ["year", nil])
        #expect(result.matches[1].groups.map(\.value) == ["1999", "12"])
        #expect(result.replaced == "2024/01 and 1999/12")
        #expect(!result.truncated)
    }

    @Test func groupThatDidNotTakePart() throws {
        let result = try RegexTester(pattern: "(a)|(b)").run(on: "b")
        #expect(result.matches.first?.groups.map(\.value) == [nil, "b"])
        #expect(result.matches.first?.groups.first?.range == nil)
    }

    @Test func rangesCountCharactersNotUTF16() throws {
        let result = try RegexTester(pattern: "ab").run(on: "👍🏽 ab")
        #expect(result.matches.first?.range == 2..<4)
        #expect(result.highlights.first == NSRange(location: 5, length: 2))
    }

    @Test func options() throws {
        #expect(try RegexTester(pattern: "abc").run(on: "ABC").matches.isEmpty)
        #expect(try RegexTester(pattern: "abc", options: .caseInsensitive).run(on: "ABC").matches.count == 1)
        #expect(try RegexTester(pattern: "^b").run(on: "a\nb").matches.isEmpty)
        #expect(try RegexTester(pattern: "^b", options: .multiline).run(on: "a\nb").matches.count == 1)
        #expect(try RegexTester(pattern: "a.b").run(on: "a\nb").matches.isEmpty)
        #expect(try RegexTester(pattern: "a.b", options: .dotAll).run(on: "a\nb").matches.count == 1)
        #expect(try RegexTester(pattern: "a b # comment", options: .extended).run(on: "ab").matches.count == 1)
    }

    @Test func invalidPatternThrows() {
        for pattern in ["(", "[a-", "*a", #"\"#] {
            #expect(throws: ToolError.self, "\(pattern)") { try RegexTester(pattern: pattern).run(on: "x") }
        }
    }

    @Test func stopsAtTheLimit() throws {
        let result = try RegexTester(pattern: "a").run(on: String(repeating: "a", count: 10), limit: 3)
        #expect(result.matches.count == 3)
        #expect(result.truncated)
        // The replace still covers every match.
        let replaced = try RegexTester(pattern: "a").run(on: "aaaa", replacement: "b", limit: 1)
        #expect(replaced.replaced == "bbbb")
    }

    @Test func runawayPatternTimesOut() {
        let text = String(repeating: "a", count: 40) + "!"
        let start = ContinuousClock.now
        #expect(throws: ToolError.self) {
            try RegexTester(pattern: "^(a+)+$").run(on: text, timeLimit: .milliseconds(300))
        }
        #expect(ContinuousClock.now - start < .seconds(3))
    }

    @Test func stopsWhenAsked() {
        #expect(throws: CancellationError.self) {
            try RegexTester(pattern: "a").run(on: "aaa", shouldStop: { true })
        }
    }

    @Test func replaceMatchesFoundation() throws {
        let cases: [(String, String, String)] = [
            (#"(\w+)@(\w+)"#, "me@home, you@work", "$2:$1"),
            ("x*", "abc", "-"),
            ("^", "a\nb", ">"),
            ("é", "café é", "e"),
            ("👍", "a👍b👍", "+"),
        ]
        for (pattern, text, template) in cases {
            let regex = try NSRegularExpression(pattern: pattern)
            let expected = regex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length), withTemplate: template)
            #expect(try RegexTester(pattern: pattern).run(on: text, replacement: template).replaced == expected, "\(pattern)")
        }
    }

    @Test func emptyMatchesDoNotLoop() throws {
        let result = try RegexTester(pattern: "x*").run(on: "abc")
        #expect(result.matches.count == 4)
    }

    @Test func namedGroupNumbering() throws {
        func index(_ pattern: String, _ name: String = "n") throws -> Int? {
            RegexTester.namedGroupIndex(name, in: try NSRegularExpression(pattern: pattern))
        }
        #expect(try index("(?:x)(?<n>y)") == 1)
        #expect(try index("(?<=a)(?<n>b)") == 1)
        #expect(try index("(?<!a)(a)(?<n>b)") == 2)
        #expect(try index(#"\((?<n>x)"#) == 1)
        #expect(try index("[(](?<n>x)") == 1)
        #expect(try index("(?<first>a)(b)(?<n>c)") == 3)
        #expect(try index("(a)", "n") == nil)
        #expect(RegexTester.groupNames(in: "(?<a>x)(?<b2>y)(?:z)") == ["a", "b2"])
    }

    @Test func namedGroupFollowedByDigit() throws {
        let pattern = "(?<y>a)(b)(c)(d)(e)(f)(g)(h)(i)(j)(k)"
        #expect(try RegexTester(pattern: pattern).run(on: "abcdefghijk", replacement: "${y}0").replaced == "a0")
        #expect(try RegexTester(pattern: "(?<y>a)").run(on: "a", replacement: "${y}${y}1").replaced == "aa1")
    }

    @Test func quotedParenthesesAreNotGroups() throws {
        let quoted = try NSRegularExpression(pattern: #"\Q(\E(x)(?<n>y)"#)
        #expect(RegexTester.namedGroupIndex("n", in: quoted) == 2)
        // An unclosed \Q quotes everything after it.
        let unclosed = try NSRegularExpression(pattern: #"\Q(((?<n>y)"#)
        #expect(RegexTester.namedGroupIndex("n", in: unclosed) == nil)
    }

    @Test func dollarZeroAndLiteralDollar() throws {
        #expect(try RegexTester(pattern: #"\d+"#).run(on: "a1b22", replacement: "[$0]").replaced == "a[1]b[22]")
        #expect(try RegexTester(pattern: "x").run(on: "x", replacement: #"\$5"#).replaced == "$5")
    }
}

// MARK: - Cron

@Suite struct CronTests {
    func runs(_ expression: String, after: String, count: Int = 3) throws -> [String] {
        let formatter = ISO8601DateFormatter()
        return try CronExpression(expression).nextRuns(after: utcDate(after), count: count, calendar: utcCalendar)
            .map { formatter.string(from: $0) }
    }

    @Test func everyFifteenMinutes() throws {
        #expect(try runs("*/15 * * * *", after: "2024-01-01T00:07:30Z")
            == ["2024-01-01T00:15:00Z", "2024-01-01T00:30:00Z", "2024-01-01T00:45:00Z"])
        // Strictly after: a time exactly on a run gives the next one.
        #expect(try runs("*/15 * * * *", after: "2024-01-01T00:15:00Z", count: 1) == ["2024-01-01T00:30:00Z"])
    }

    @Test func weekdaysSkipTheWeekend() throws {
        // 2024-01-05 is a Friday.
        #expect(try runs("0 9 * * 1-5", after: "2024-01-05T10:00:00Z", count: 2)
            == ["2024-01-08T09:00:00Z", "2024-01-09T09:00:00Z"])
        #expect(try runs("0 9 * * mon-fri", after: "2024-01-05T10:00:00Z", count: 1) == ["2024-01-08T09:00:00Z"])
    }

    @Test func eitherDayFieldMatchesWhenBothAreSet() throws {
        // The 13th, or any Friday.
        #expect(try runs("0 0 13 * 5", after: "2024-01-01T00:00:00Z")
            == ["2024-01-05T00:00:00Z", "2024-01-12T00:00:00Z", "2024-01-13T00:00:00Z"])
        // With one of them *, only the other counts.
        #expect(try runs("0 0 13 * *", after: "2024-01-01T00:00:00Z", count: 1) == ["2024-01-13T00:00:00Z"])
    }

    @Test func sundayAsSevenAndNames() throws {
        // 2024-01-07 is a Sunday.
        #expect(try runs("0 0 * * 7", after: "2024-01-01T00:00:00Z", count: 1) == ["2024-01-07T00:00:00Z"])
        #expect(try runs("0 0 * * SUN", after: "2024-01-01T00:00:00Z", count: 1) == ["2024-01-07T00:00:00Z"])
        #expect(try runs("0 0 1 JUL *", after: "2024-01-01T00:00:00Z", count: 1) == ["2024-07-01T00:00:00Z"])
    }

    @Test func shortcutsAndLeapDays() throws {
        #expect(try runs("@yearly", after: "2024-06-01T00:00:00Z", count: 1) == ["2025-01-01T00:00:00Z"])
        #expect(try runs("@hourly", after: "2024-06-01T00:00:00Z", count: 1) == ["2024-06-01T01:00:00Z"])
        #expect(try runs("0 12 29 2 *", after: "2024-03-01T00:00:00Z", count: 1) == ["2028-02-29T12:00:00Z"])
    }

    @Test func impossibleScheduleEndsQuickly() throws {
        #expect(try runs("0 0 30 2 *", after: "2024-01-01T00:00:00Z").isEmpty)
        #expect(try runs("0 0 31 4,6,9,11 *", after: "2024-01-01T00:00:00Z").isEmpty)
    }

    @Test func listsRangesAndSteps() throws {
        let cron = try CronExpression("5,10-12,50-59/5 0-6/3 1 1 *")
        #expect(cron.minute.values == [5, 10, 11, 12, 50, 55])
        #expect(cron.hour.values == [0, 3, 6])
        #expect(try CronExpression("5/20 * * * *").minute.values == [5, 25, 45])
        #expect(try CronExpression("* * * * */2").dayOfWeek.values == [0, 2, 4, 6])
    }

    @Test func rejectsBadInput() {
        for text in ["", "* * * *", "60 * * * *", "* 24 * * *", "* * 0 * *", "* * * 13 *", "* * * * 8",
                     "*/0 * * * *", "5-1 * * * *", "a * * * *", "1,,2 * * * *", "1-2-3 * * * *", "* * * * * *", "@reboot"] {
            #expect(throws: ToolError.self, "\(text)") { try CronExpression(text) }
        }
    }

    @Test func starStepInADayFieldNeedsBothDays() throws {
        // Odd days that are also Mondays, as Vixie cron does. Jan 2024: Mondays are 1, 8, 15, 22, 29.
        #expect(try runs("0 0 */2 * 1", after: "2023-12-31T00:00:00Z", count: 3)
            == ["2024-01-01T00:00:00Z", "2024-01-15T00:00:00Z", "2024-01-29T00:00:00Z"])
        #expect(try CronExpression("0 0 */2 * 1").description.contains(" and on Monday"))
        #expect(try CronExpression("*/15 * * * *").description == "Every 15 minutes")
    }

    @Test func repeatedHourRunsOnce() throws {
        var newYork = Calendar(identifier: .gregorian)
        newYork.timeZone = TimeZone(identifier: "America/New_York")!
        // Clocks went back at 2:00 on 2024-11-03, so 01:30 happened twice.
        let runs = try CronExpression("30 1 * * *").nextRuns(after: utcDate("2024-11-02T12:00:00Z"), count: 3, calendar: newYork)
        let days = runs.map { newYork.component(.day, from: $0) }
        #expect(days == [3, 4, 5])
    }

    @Test func explainsInWords() throws {
        #expect(try CronExpression("* * * * *").description == "Every minute")
        #expect(try CronExpression("*/5 * * * *").description == "Every 5 minutes")
        #expect(try CronExpression("0 * * * *").description == "Every hour, on the hour")
        #expect(try CronExpression("30 9 * * 1-5").description == "At 09:30, Monday through Friday")
        #expect(try CronExpression("0 0 * * 0,6").description == "At 00:00, on weekends")
        #expect(try CronExpression("0 0 1 1 *").description == "At 00:00, on day 1 of the month, in January")
        #expect(try CronExpression("0 0 13 * 5").description == "At 00:00, on day 13 of the month or on Friday")
        #expect(try CronExpression("0 9,17 * * *").description == "At 09:00 and 17:00")
        #expect(try CronExpression("*/10 9-17 * * *").description == "Every 10 minutes during hours 09:00–17:59")
        #expect(try CronExpression("0 */2 * * *").description == "Every 2 hours, on the hour")
        #expect(try CronExpression("15 */6 * * *").description == "Every 6 hours at minute 15")
    }
}

// MARK: - Color

@Suite struct ColorTests {
    @Test func readsHex() throws {
        #expect(ColorValue.parse("#ff8000")?.hex == "#FF8000")
        #expect(ColorValue.parse("FF8000")?.hex == "#FF8000")
        #expect(ColorValue.parse("#f80")?.hex == "#FF8800")
        #expect(ColorValue.parse("#0f08")?.hex == "#00FF0088")
        #expect(ColorValue.parse("#11223344")?.hex == "#11223344")
        #expect(ColorValue.parse("0xABCDEF")?.hex == "#ABCDEF")
        for bad in ["", "#12", "#12345", "#ggg", "red", "#1234567"] {
            #expect(ColorValue.parse(bad) == nil, "\(bad)")
        }
    }

    @Test func readsFunctions() {
        #expect(ColorValue.parse("rgb(255, 0, 0)")?.hex == "#FF0000")
        #expect(ColorValue.parse("rgb(255 128 0 / 50%)")?.hex == "#FF800080")
        #expect(ColorValue.parse("rgba(0,0,255,0.5)")?.hex == "#0000FF80")
        #expect(ColorValue.parse("rgb(100%, 0%, 0%)")?.hex == "#FF0000")
        #expect(ColorValue.parse("hsl(120, 100%, 50%)")?.hex == "#00FF00")
        #expect(ColorValue.parse("hsl(240deg 100% 50%)")?.hex == "#0000FF")
        #expect(ColorValue.parse("hsl(-120, 100%, 50%)")?.hex == "#0000FF")
        #expect(ColorValue.parse("hsla(0, 0%, 100%, .25)")?.hex == "#FFFFFF40")
        for bad in ["rgb(300,0,0)", "rgb(1,2)", "rgb(1,2,3,4,5)", "hsl(0, 50, 50)", "rgb(a,b,c)", "rgb(1,2,3", "rgbx(1,2,3)",
                    "rgba(0,0,0,2)"] {
            #expect(ColorValue.parse(bad) == nil, "\(bad)")
        }
    }

    @Test func writesFormats() throws {
        let orange = try #require(ColorValue.parse("#ff8000"))
        #expect(orange.rgb == "rgb(255 128 0)")
        #expect(orange.hslString == "hsl(30 100% 50%)")
        let translucent = try #require(ColorValue.parse("#00000080"))
        #expect(translucent.rgb == "rgb(0 0 0 / 0.502)")
        #expect(ColorValue.parse("#808080")?.hslString == "hsl(0 0% 50%)")
        #expect(ColorValue.white.swiftUI == "Color(red: 1, green: 1, blue: 1)")
    }

    @Test func hslRoundTripsThroughHex() throws {
        for hex in ["#123456", "#FEDCBA", "#00FF7F", "#7F00FF", "#000000", "#FFFFFF", "#C0FFEE", "#FF0080"] {
            let color = try #require(ColorValue.parse(hex))
            let (h, s, l) = color.hsl
            #expect(ColorValue.fromHSL(hue: h, saturation: s, lightness: l).hex == hex, "\(hex)")
        }
    }

    @Test func contrast() throws {
        #expect(abs(ColorValue.contrast(.black, .white) - 21) < 0.001)
        #expect(abs(ColorValue.contrast(.white, .white) - 1) < 0.001)
        let gray = try #require(ColorValue.parse("#777777"))
        let grade = ColorValue.grade(gray, on: .white)
        #expect(abs(grade.ratio - 4.48) < 0.01)
        #expect(!grade.normalAA)
        #expect(grade.largeAA)
        #expect(ColorValue.grade(try #require(ColorValue.parse("#767676")), on: .white).normalAA)
        // Half-transparent black on white is mid gray, not black.
        let half = try #require(ColorValue.parse("#00000080"))
        #expect(ColorValue.contrast(half, .white) < 5)
    }

    @Test func clampsOutOfRange() {
        let color = ColorValue(red: 2, green: -1, blue: .nan)
        #expect(color.hex == "#FF0000")
    }
}

// MARK: - QR

@Suite struct QRCodeTests {
    @Test func makesImages() throws {
        let image = try #require(QRCodeMaker.image(for: "http://192.168.1.5:3000", scale: 4))
        #expect(image.width == image.height)
        #expect(image.width % 4 == 0)
        #expect(QRCodeMaker.image(for: "") == nil)
        #expect(QRCodeMaker.image(for: String(repeating: "a", count: QRCodeMaker.byteLimit + 1)) == nil)
        for level in QRCodeMaker.Correction.allCases {
            #expect(QRCodeMaker.image(for: "hello", correction: level) != nil)
        }
        let bigger = try #require(QRCodeMaker.image(for: "hello", correction: .high, scale: 1))
        let smaller = try #require(QRCodeMaker.image(for: "hello", correction: .low, scale: 1))
        #expect(bigger.width >= smaller.width)
    }

    @Test func swapsLocalhost() {
        #expect(QRCodeMaker.replacingLocalhost(in: "http://localhost:3000/a?b=1#c", with: "192.168.1.5") == "http://192.168.1.5:3000/a?b=1#c")
        #expect(QRCodeMaker.replacingLocalhost(in: "http://127.0.0.1:8080", with: "10.0.0.2") == "http://10.0.0.2:8080")
        #expect(QRCodeMaker.replacingLocalhost(in: "http://LOCALHOST", with: "10.0.0.2") == "http://10.0.0.2")
        #expect(QRCodeMaker.replacingLocalhost(in: "https://example.com", with: "10.0.0.2") == "https://example.com")
        #expect(QRCodeMaker.replacingLocalhost(in: "localhost is fine", with: "10.0.0.2") == "localhost is fine")
        #expect(QRCodeMaker.pointsToLocalhost("http://localhost:5173"))
        #expect(!QRCodeMaker.pointsToLocalhost("https://github.com"))
    }

    @Test func localAddressLooksLikeIPv4() {
        if let address = QRCodeMaker.localNetworkAddress() {
            #expect(address.split(separator: ".").count == 4)
            #expect(!address.hasPrefix("127."))
        }
    }
}

// MARK: - Ports

@Suite struct PortListTests {
    let sample = """
    p123
    cnode
    Lparth
    f22
    n*:3000
    f23
    n[::1]:3000
    f24
    n127.0.0.1:9229
    p456
    cpostgres
    Lpostgres
    f5
    n127.0.0.1:5432
    f6
    n[::1]:5432
    p789
    cweird
    f1
    nnot-an-address
    """

    @Test func parsesLsofFields() {
        let ports = PortList.parse(sample)
        #expect(ports.map(\.port) == [3000, 5432, 9229])
        let node = ports[0]
        #expect(node.pid == 123)
        #expect(node.command == "node")
        #expect(node.user == "parth")
        #expect(node.addresses == ["*", "::1"])
        #expect(!node.isLocalOnly)
        #expect(ports[1].isLocalOnly)
        #expect(ports[1].addresses == ["127.0.0.1", "::1"])
        #expect(ports[2].pid == 123)
    }

    @Test func handlesEmptyAndPartialOutput() {
        #expect(PortList.parse("").isEmpty)
        #expect(PortList.parse("n*:80").isEmpty)
        #expect(PortList.parse("p1\nn*:99999").isEmpty)
        #expect(PortList.parse("p1\r\ncx\r\nn*:80\r\n").first?.command == "x")
    }

    @Test func searches() {
        let ports = PortList.parse(sample)
        #expect(ports.filter { PortList.matches($0, query: ":3000") }.map(\.port) == [3000])
        #expect(ports.filter { PortList.matches($0, query: "54") }.map(\.port) == [5432])
        #expect(ports.filter { PortList.matches($0, query: "POST") }.map(\.port) == [5432])
        #expect(ports.filter { PortList.matches($0, query: "456") }.map(\.port) == [5432])
        #expect(ports.filter { PortList.matches($0, query: " ") }.count == 3)
    }
}

// MARK: - Clipboard detection

@Suite struct ClipboardDetectorTests {
    let now = utcDate("2025-06-01T00:00:00Z")
    func kinds(_ text: String) -> [ClipboardDetection.Kind] { ClipboardDetector.detect(text, now: now).map(\.kind) }

    @Test func recognizesEachKind() {
        let jwt = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIxMjM0NTY3ODkwIiwibmFtZSI6IkpvaG4gRG9lIiwiaWF0IjoxNTE2MjM5MDIyfQ.SflKxwRJSMeKKF2QT4fwpMeJf36POk6yJV_adQssw5c"
        #expect(kinds(jwt) == [.jwt])
        #expect(kinds("  {\"a\": 1}\n") == [.json])
        #expect(kinds("[1, 2, 3]") == [.json])
        #expect(kinds("https://example.com/?a=1&b=2") == [.url])
        #expect(kinds("a%20b%2Fc") == [.encodedURL])
        #expect(kinds("1700000000") == [.timestamp])
        #expect(kinds("1700000000000") == [.timestamp])
        #expect(kinds("#ff0000") == [.color])
        #expect(kinds("#f80") == [.color])
        #expect(kinds("#00000080") == [.color])
        #expect(kinds("rgb(1, 2, 3)") == [.color])
        #expect(kinds("*/5 * * * *") == [.cron])
        #expect(kinds("@daily") == [.cron])
        #expect(kinds("SGVsbG8gd29ybGQh") == [.base64])
    }

    @Test func detailsAndRouting() throws {
        let detection = try #require(ClipboardDetector.detect("1700000000", now: now).first)
        #expect(detection.toolID == "timestamp")
        #expect(detection.detail == "2023-11-14T22:13:20Z")
        #expect(ClipboardDetector.detect("SGVsbG8gd29ybGQh", now: now).first?.detail == "Hello world!")
        #expect(ClipboardDetector.detect("{\"a\":1,\"b\":2}", now: now).first?.detail == "Object with 2 keys")
        #expect(ClipboardDetector.detect(" https://x.com ", now: now).first?.text == "https://x.com")
        for detection in ClipboardDetector.detect("https://x.com/?q=1", now: now) {
            #expect(detection.toolID == "url")
        }
    }

    @Test func leavesOrdinaryTextAlone() {
        for text in ["", "   ", "Hello world", "cafe", "12345", "123456789012", "1 2 3 4 5", "{not json",
                     "deadbeefdeadbeefdeadbeefdeadbeef", "www.example.com", "abcdefghijkl", "Password1234",
                     "9999999999999", "0000000000", "user@example.com", "ftp://files.example.com",
                     "#123", "#1234", "#bad", "#12", "2125551234", "3105551234", "1000000000"] {
            #expect(kinds(text).isEmpty, "\(text)")
        }
    }

    @Test func skipsHugeClipboards() {
        let huge = "[" + String(repeating: "1,", count: ClipboardDetector.sizeLimit) + "1]"
        #expect(kinds(huge).isEmpty)
    }
}
