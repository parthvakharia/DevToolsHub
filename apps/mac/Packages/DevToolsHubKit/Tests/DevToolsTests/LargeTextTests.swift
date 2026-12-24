import Foundation
import Testing
@testable import DevTools

@Suite struct JSONCheckerTests {
    private func check(_ text: String) throws { try TextBytes(text).withBytes(JSONChecker.check) }

    @Test(arguments: ["{}", " [ ] ", "0", "-0.5e+10", "\"a\\u00e9\\n\"", "[1,{\"a\":[null,true,false]}]", "\u{feff}{\"é\":\"😀\"}"])
    func accepts(_ text: String) throws { try check(text) }

    @Test(arguments: [
        "", " ", "[1,2,]", "{\"a\":1,}", "[01]", "[1.]", "[-]", "[1e]", "{a:1}", "{\"a\" 1}", "{\"a\":}", "[1 2]", "[1}", "{\"a\":1]",
        "[", "]", "\"a", "\"a\nb\"", "\"\\x\"", "\"\\u12g4\"", "\"\\u12", "\"\\", "tru", "truex", "[1] 2", "NaN", "{\"a\"", "[,1]",
        String(repeating: "[", count: 600) + String(repeating: "]", count: 600),
    ])
    func rejects(_ text: String) { #expect(throws: ToolError.self) { try check(text) } }

    @Test func saysWhere() {
        #expect(throws: ToolError("Invalid JSON near line 2, column 5. A : is missing after the key.")) { try check("{\n\"é\" 2}") }
    }

    /// Any mistake must be reported, not crash.
    @Test func survivesDamagedText() {
        let source = Array(#"{"a":[1,-2.5e3,"x\"\u00e9",{"b":null}],"c":{"d":[true,false,[]]}}"#.utf8)
        for _ in 0..<5000 {
            var bytes = source
            for _ in 0..<Int.random(in: 1...3) { bytes[Int.random(in: 0..<bytes.count)] = source.randomElement()! }
            let text = String(decoding: bytes.prefix(Int.random(in: 0...bytes.count)), as: UTF8.self)
            let isValid = (try? check(text)) != nil
            if isValid {
                #expect((try? JSONSerialization.jsonObject(with: Data(text.utf8), options: .fragmentsAllowed)) != nil, "\(text)")
                #expect((try? JSONTree(text)) != nil)
            }
        }
    }
}

@Suite struct TextRowsTests {
    @Test(arguments: ["", "a", "a\n", "\n\n", "ab\r\ncd", String(repeating: "x", count: 25), "日本語日本語\ncafe\u{301} 😀😀\tz"])
    func coversTheWholeText(_ text: String) throws {
        let rows = try TextRows(TextBytes(text), columns: 10)
        let all = rows.rows(from: 0, count: .max / 2)
        #expect(all.count == rows.count)
        #expect(all.first?.range.lowerBound == 0)
        #expect(zip(all, all.dropFirst()).allSatisfy { $0.next == $1.range.lowerBound })
        #expect(all.last?.range.upperBound == text.utf8.count)
        #expect(all.allSatisfy { !rows.source.string(in: $0.range).contains("\u{fffd}") })
    }

    @Test func knowsWhatATextBoxCantShow() {
        #expect(!TextBytes(String(repeating: "short line\n", count: 50_000)).isLarge)
        #expect(TextBytes(String(repeating: "short line\n", count: 100_000)).isLarge)
        #expect(TextBytes("a\n" + String(repeating: "x", count: 150_000)).isLarge)
    }

    @Test func findsAnyRowInLongText() throws {
        let text = (0..<3000).map { String(repeating: "\($0) ", count: $0 % 40) }.joined(separator: "\n")
        let rows = try TextRows(TextBytes(text), columns: 30)
        let all = rows.rows(from: 0, count: rows.count)
        for index in stride(from: 0, to: rows.count, by: 37) {
            #expect(rows.rows(from: index, count: 1) == [all[index]])
            #expect(rows.row(containing: all[index].range.lowerBound) == index)
        }
        #expect(rows.row(containing: text.utf8.count) == rows.count - 1)
    }
}

@Suite struct JSONTreeTests {
    private func open(_ tree: inout JSONTree, _ path: JSONTree.Path) throws {
        let row = try #require(tree.index(of: path).flatMap { tree.row(at: $0) })
        tree.open(path, try #require(try tree.scan(row)))
    }

    @Test func opensOneLevelAtFirst() throws {
        let tree = try JSONTree(#" { "a" : [1, 2] , "b c":{"d":"x\"y"}, "e":null } "#)
        #expect(tree.rowCount == 4)
        #expect(tree.row(at: 0)?.childCount == 3)
        #expect((1...3).map { tree.row(at: $0)!.kind } == [.array, .object, .null])
        #expect((1...3).allSatisfy { !tree.row(at: $0)!.isOpen })
        #expect(tree.row(at: 4) == nil)
        #expect(try JSONTree("[]").rowCount == 1)
        #expect(try JSONTree("42").rowCount == 1)
    }

    @Test func opensAndCloses() throws {
        var tree = try JSONTree(#"{"a":[1,2],"b c":{"d":["x\"y",{"k":5}]},"e":null}"#)
        try open(&tree, [1])
        try open(&tree, [0])
        try open(&tree, [1, 0])
        #expect(tree.rowCount == 9)
        let rows = (0..<9).map { tree.row(at: $0)! }
        #expect(rows.map(\.path) == [[], [0], [0, 0], [0, 1], [1], [1, 0], [1, 0, 0], [1, 0, 1], [2]])
        #expect(rows.enumerated().allSatisfy { tree.index(of: $1.path) == $0 })
        #expect(tree.valuePreview(rows[6]) == #""x\"y""#)
        #expect(try tree.valueText(rows[4]) == #"{"d":["x\"y",{"k":5}]}"#)
        #expect(tree.pathText(rows[7]) == #"$["b c"].d[1]"#)
        tree.close([1])
        #expect(tree.rowCount == 6)
        #expect(tree.index(of: [1, 0]) == nil)
        tree.close([])
        #expect(tree.rowCount == 1)
    }

    @Test func findsAnyChildOfALongList() throws {
        let values = (0..<20_000).map { $0 % 7 == 0 ? "[\($0), {}]" : "\($0)" }
        var tree = try JSONTree("[" + values.joined(separator: " ,\n") + "]")
        #expect(tree.rowCount == 20_001)
        for index in stride(from: 0, to: values.count, by: 331) { #expect(try tree.valueText(tree.row(at: index + 1)!) == values[index]) }
        try open(&tree, [14_000])
        try open(&tree, [7])
        #expect(tree.row(at: tree.rowCount - 1)?.path == [19_999])
        #expect(tree.row(at: 9)?.path == [7, 0])
        #expect(tree.row(at: 14_005)?.path == [14_000, 1])
    }

    @Test func findsTheItemAtAPosition() throws {
        let text = #"{"a":[1,{"deep":"needle"}],"b":{"k":2}, "needle":0 }"#
        func path(_ position: Int) throws -> JSONTree.Path {
            var tree = try JSONTree(text)
            let (path, toOpen) = try tree.locate(position)
            for item in toOpen { tree.open(item.path, item.children) }
            #expect(tree.index(of: path) != nil)
            return path
        }
        let search = try TextSearch("NEEDLE", in: TextBytes(text))
        #expect(search.count == 2)
        #expect(try path(search.match(0)!.range.lowerBound) == [0, 1, 0])
        #expect(try path(search.match(1)!.range.lowerBound) == [2])
        #expect(try path(0) == [])
        #expect(try path(text.utf8.count - 1) == [])
        for position in 0..<text.utf8.count { _ = try path(position) }
    }

    @Test func shortensLongValues() throws {
        let tree = try JSONTree("[\"" + String(repeating: "é", count: 5000) + "\"]")
        let preview = tree.valuePreview(tree.row(at: 1)!)
        #expect(preview.hasSuffix("é…") && preview.utf8.count < 700)
    }
}

@Suite struct TextSearchTests {
    @Test func findsEveryMatchInOrder() throws {
        let text = (0..<40_000).map { "Item \($0) é" }.joined(separator: "\n")
        let source = TextBytes(text)
        let search = try TextSearch("iTEM 1", in: source)
        var expected = 0, from = text.startIndex
        while let range = text.range(of: "item 1", options: .caseInsensitive, range: from..<text.endIndex) {
            expected += 1
            from = range.upperBound
        }
        #expect(search.count == expected)
        for number in stride(from: 0, to: search.count, by: 97) {
            let match = try #require(search.match(number))
            #expect(source.string(in: match.range) == "Item 1")
            #expect(search.match(from: match.range.lowerBound) == match)
            #expect(search.match(from: match.range.lowerBound + 1) == search.match(number + 1) ?? search.match(0))
        }
        #expect(search.match(search.count) == nil)
        #expect(search.match(from: source.count) == search.match(0))
        #expect(try TextSearch("É", in: source).count == 0)
        #expect(try TextSearch("", in: source).count == 0)
        #expect(try TextSearch("x", in: TextBytes("")).count == 0)
    }

    /// Text is read a megabyte at a time.
    @Test func findsMatchesAcrossPieces() throws {
        let text = String(repeating: "a", count: 1 << 20 - 2) + "needle" + String(repeating: "a", count: 1 << 20) + "needle"
        #expect(try TextSearch("needle", in: TextBytes(text)).count == 2)
        #expect(try TextSearch("aa", in: TextBytes(String(repeating: "a", count: 3 << 20 + 1))).count == (3 << 20 + 1) / 2)
    }

    @Test func highlightsPartOfAText() {
        let source = TextBytes("abc abc abc")
        #expect(TextSearch.ranges(of: "ABC", in: source, touching: 5..<9) == [4..<7, 8..<11])
        #expect(TextSearch.ranges(of: "", in: source, touching: 0..<11).isEmpty)
    }
}

@Suite struct XMLCheckerTests {
    @Test(arguments: [
        ("<a>\n <b></a>", "A closing tag doesn’t match its opening tag."), ("<a>", "The document ends too early."),
        ("<a/><b/>", "There’s something extra after the end."), ("<a>&x;</a>", "It uses an entity that isn’t defined."),
        (" ", "There’s no XML here."), ("<a b='1' b='2'/>", "A tag has the same attribute twice."),
        ("<?xml version=\"1.0\" encoding \"UTF-8\"?><a/>", "Invalid XML"),
    ])
    func explainsMistakes(_ text: String, _ reason: String) {
        #expect { try XMLText.format(text, indent: "") } throws: { $0.localizedDescription.contains(reason) }
    }

    @Test func keepsMixedContent() throws {
        let text = "<r><p>Hi <b>you <i>there</i></b></p><q><![CDATA[ x ]]></q><s  a = '> \"  /'  /></r>"
        #expect(try XMLText.format(text, indent: " ")
            == "<r>\n <p>Hi <b>you <i>there</i></b></p>\n <q><![CDATA[ x ]]></q>\n <s a = '> \"  /' />\n</r>\n")
        #expect(try XMLText.minify(XMLText.format(text, indent: " ")) == "<r><p>Hi <b>you <i>there</i></b></p><q><![CDATA[ x ]]></q><s a = '> \"  /' /></r>")
    }
}
