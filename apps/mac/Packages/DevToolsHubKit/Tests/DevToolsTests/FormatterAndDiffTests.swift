import Foundation
import Testing
@testable import DevTools

@Suite struct FormatterTests {
    @Test func formatsEachLanguage() async throws {
        #expect(try await TextFormatter.run(.format, .css, "a{color:red}") == "a {\n  color: red;\n}\n")
        #expect(try await TextFormatter.run(.format, .css, "a{color:red}", indent: .tab) == "a {\n\tcolor: red;\n}\n")
        #expect(try await TextFormatter.run(.format, .html, "<div><p>Hi</p></div>") == "<div><p>Hi</p></div>\n")
        #expect(try await TextFormatter.run(.format, .yaml, "# note\na:   1\n") == "# note\na: 1\n")
        #expect(try await TextFormatter.run(.format, .json, "{\"a\":1}", indent: .four) == "{\n    \"a\": 1\n}")
    }

    @Test(arguments: [(FormatLanguage.json, "{"), (.css, "a{color"), (.yaml, "a: [1\nb: 2"), (.toml, "a ="), (.xml, "<a><b></a>")])
    func reportsMistakes(_ language: FormatLanguage, _ text: String) async {
        await #expect(throws: ToolError.self) { try await TextFormatter.run(.format, language, text) }
    }

    @Test func tomlKeepsCommentsAndStrings() async throws {
        let source = "# top\na=\"x=1\"  # note\n[b . \"c d\"]\nlist=[\n1, # one\n[2,3],\n]\ntext='''\n  [keep]=  this'''\n"
        let expected = "# top\na = \"x=1\" # note\n\n[b.\"c d\"]\nlist = [\n  1, # one\n  [2, 3],\n]\ntext = '''\n  [keep]=  this'''\n"
        #expect(try await TextFormatter.run(.format, .toml, source) == expected)
        #expect(try await TextFormatter.run(.format, .toml, expected) == expected)
    }

    @Test func convertsToJSONWithoutLosingNumbersOrOrder() async throws {
        let yaml = try await TextFormatter.run(.convertToJSON, .yaml, "z: 12345678901234567890\na: [yes, ~]\n")
        #expect(try JSONText.minify(yaml) == #"{"z":12345678901234567890,"a":["yes",null]}"#)
        let toml = try await TextFormatter.run(.convertToJSON, .toml, "n = 9007199254740993\nd = 1979-05-27\n")
        #expect(try JSONText.minify(toml) == #"{"n":9007199254740993,"d":"1979-05-27"}"#)
    }
}

@Suite struct LanguageDetectorTests {
    @Test(arguments: [
        ("{\"a\":1}", FormatLanguage.json), ("\n [1, 2]", .json), ("[]", .json), ("[{\"a\"", .json), ("[true, 1]", .json), ("{}", .json),
        ("<?xml version=\"1.0\"?><html/>", .xml), ("<users><u id=\"1\"/></users>", .xml), ("\u{feff}<note>hi</note>", .xml),
        ("<!-- c --><ns:a xmlns:ns=\"u\"/>", .xml), ("<svg xmlns=\"http://www.w3.org/2000/svg\"/>", .xml), ("<address><city/></address>", .xml),
        ("<!DOCTYPE html>\n<html>", .html), ("<div class=\"a\">x</div>", .html), ("<!-- c -->\n<p>x</p>", .html), ("<br/>", .html),
        ("a{color:red}", .css), (".a > b:hover, #c {\n  margin: 0;\n}", .css), ("/* x */\n@media print { a { b: c } }", .css), (":root { --x: 1px; }", .css),
        ("# c\n[package]\nname = \"x\"", .toml), ("a = 1\nb = \"c\"", .toml), ("[[bin]]\nx = 1", .toml), ("a.b = [1]", .toml),
        ("---\na: 1", .yaml), ("# c\nname: x\nitems:\n  - a\n", .yaml), ("- a\n- b", .yaml), ("version: '3'\nservices:\n  web:\n", .yaml),
    ])
    func recognizes(_ text: String, _ language: FormatLanguage) { #expect(FormatLanguage.detect(text) == language) }

    @Test(arguments: [
        "", "  \n", "hello world", "Note: this is a sentence.", "asd{]<>:;'", "1 < 2", "< 5", "let x = y", "func a() { b() }", "(a)", "SELECT * FROM t;",
        "Dear all,\nplease note: this", "https://example.com/a?b=c",
    ])
    func leavesOtherTextAlone(_ text: String) { #expect(FormatLanguage.detect(text) == nil) }
}

@Suite struct PasteDetectionTests {
    @Test func onlyNewTextCounts() {
        #expect(FormatLanguage.isPaste("{\"a\": 1}", over: ""))
        #expect(FormatLanguage.isPaste("a12345b", over: "ab"))
        #expect(FormatLanguage.isPaste("[1, 2, 3]", over: "something else"))
        #expect(!FormatLanguage.isPaste("abc", over: "ab"))
        // Deleting a lot isn't pasting.
        #expect(!FormatLanguage.isPaste("ab", over: "a12345b"))
        #expect(!FormatLanguage.isPaste("{\"a\": 1}", over: "{\"a\": 1, \"b\": [1, 2, 3]}"))
        #expect(!FormatLanguage.isPaste("", over: "a12345b"))
    }
}

@Suite struct MinifierTests {
    @Test func cssKeepsSpacesThatMatter() {
        #expect(Minifier.css("a :hover , b {\n  color : red ;\n  margin: 0 auto;\n}\n") == "a :hover,b{color :red;margin:0 auto}")
        #expect(Minifier.css("a{width:calc(1px + 2px)}") == "a{width:calc(1px + 2px)}")
        #expect(Minifier.css("a/* x */.b{}/*! license */") == "a/**/.b{}/*! license */")
    }

    @Test func cssLeavesStringsAndAddressesAlone() {
        let source = #"a{content:"  ;  }\"  ";background:url(data:image/png;base64,a//b,c)}"#
        #expect(Minifier.css(source) == source)
    }

    @Test func htmlKeepsVisibleSpaces() {
        let source = "<!doctype html>\n<html>\n<head>\n<title>T</title>\n</head>\n<body>\n<!-- x -->\n<b>a</b>\n  <i>b</i>\n<pre>\n  keep  </pre></body></html>\n"
        #expect(Minifier.html(source) == "<!doctype html><html><head><title>T</title></head><body><b>a</b> <i>b</i> <pre>\n  keep  </pre></body></html>")
        #expect(Minifier.html("<a  href=x  />1 < 2") == "<a href=x />1 < 2")
        #expect(Minifier.html("<script>a  <  b</script>") == "<script>a  <  b</script>")
    }
}

@Suite struct XMLTests {
    let source = "<?xml version=\"1.0\" encoding=\"UTF-16\"?><a  x=\"1 > 0\"><!-- n --><b>t <i>m</i></b><c/><d> </d></a>"

    @Test func formatsWithoutTouchingText() throws {
        let formatted = try XMLText.format(source, indent: "  ")
        #expect(formatted == """
        <?xml version="1.0" encoding="UTF-16"?>
        <a x="1 > 0">
          <!-- n -->
          <b>t <i>m</i></b>
          <c/>
          <d> </d>
        </a>

        """)
        #expect(try XMLText.format(formatted, indent: "  ") == formatted)
    }

    @Test func minifies() throws {
        let formatted = try XMLText.format(source, indent: "\t")
        #expect(try XMLText.minify(formatted)
            == "<?xml version=\"1.0\" encoding=\"UTF-16\"?><a x=\"1 > 0\"><b>t <i>m</i></b><c/><d> </d></a>")
    }

    @Test func respectsPreservedSpace() throws {
        let text = "<a xml:space=\"preserve\"> <b/> </a>"
        #expect(try XMLText.minify(text) == text)
    }
}

@Suite struct DiffTests {
    private func text(_ line: DiffLine?) -> String? { line?.spans.map(\.text).joined() }

    @Test func alignsLinesAndMarksWords() {
        let diff = TextDiff("one\nlet a = 1\nend", "one\nlet a = 2\nnew\nend")
        #expect(diff.rows.map(\.isSame) == [true, false, false, true])
        #expect(diff.rows[1].right?.spans == [DiffSpan(text: "let a = ", isChanged: false), DiffSpan(text: "2", isChanged: true)])
        #expect(diff.rows[2].left == nil)
        #expect(diff.rows[3].right?.number == 4)
        #expect((diff.removed, diff.added) == (1, 2))
    }

    @Test func appliesOptions() {
        var options = DiffOptions()
        #expect(!TextDiff("A  b", "a b", options: options).isIdentical)
        options.ignoresCase = true
        options.ignoresWhitespace = true
        #expect(TextDiff("A  b", "a b", options: options).isIdentical)
        #expect(TextDiff("a\r\nb", "a\nb").isIdentical)
        #expect(TextDiff("", "").rows.isEmpty)
        // Comparing the words of a line this long would take minutes.
        let long = String(repeating: "a,", count: 1_000_000)
        #expect(TextDiff(long, long + "b").removed == 1)
    }

    @Test func hidesDistantLinesAndOrdersInline() {
        let left = (1...20).map(String.init)
        var right = left
        right[9] = "x"
        right[10] = "y"
        let diff = TextDiff(left.joined(separator: "\n"), right.joined(separator: "\n"))
        let items = diff.items(context: 3, inline: true)
        #expect(items.first == .skipped(6))
        #expect(items.last == .skipped(6))
        let changed = items.compactMap { item -> String? in
            guard case .row(let row) = item, !row.isSame else { return nil }
            return text(row.left) ?? text(row.right)
        }
        #expect(changed == ["10", "11", "x", "y"])
    }

    @Test func rebuildsBothTextsFromRandomEdits() {
        for _ in 0..<200 {
            let left = (0..<Int.random(in: 0...30)).map { _ in String(Int.random(in: 0...8)) }
            let right = (0..<Int.random(in: 0...30)).map { _ in String(Int.random(in: 0...8)) }
            let diff = TextDiff(left.joined(separator: "\n"), right.joined(separator: "\n"))
            #expect(diff.rows.compactMap { text($0.left) } == left)
            #expect(diff.rows.compactMap { text($0.right) } == right)
            #expect(diff.rows.filter(\.isSame).allSatisfy { text($0.left) == text($0.right) })
        }
    }
}
