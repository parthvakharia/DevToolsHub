import Testing
@testable import Core

@Suite struct FuzzyMatchTests {
    @Test func matchesLettersInOrder() {
        #expect(FuzzyMatch.score("uuid", in: "Copy new UUID") != nil)
        #expect(FuzzyMatch.score("cnu", in: "Copy new UUID") != nil)
        #expect(FuzzyMatch.score("xyz", in: "Copy new UUID") == nil)
        #expect(FuzzyMatch.score("diuu", in: "UUID") == nil)
        #expect(FuzzyMatch.score("", in: "Anything") == 0)
        #expect(FuzzyMatch.score("  ", in: "Anything") == 0)
        #expect(FuzzyMatch.score("é", in: "Cafe") != nil)
        #expect(FuzzyMatch.score("a", in: "") == nil)
    }

    @Test func ranksPrefixAndWordStartsHigher() throws {
        let prefix = try #require(FuzzyMatch.score("hash", in: "Hash"))
        let later = try #require(FuzzyMatch.score("hash", in: "SHA-256 hash of the clipboard"))
        #expect(prefix > later)
        let wordStarts = try #require(FuzzyMatch.score("ka", in: "Keep Awake"))
        let scattered = try #require(FuzzyMatch.score("ka", in: "Bookmarks"))
        #expect(wordStarts > scattered)
        let together = try #require(FuzzyMatch.score("jwt", in: "Decode JWT"))
        let apart = try #require(FuzzyMatch.score("jwt", in: "Jumbo wide text"))
        #expect(together > 0 && apart > 0)
    }

    @Test func keywordsCountButLess() throws {
        #expect(FuzzyMatch.score("epoch", title: "Timestamp", keywords: ["unix", "epoch"]) != nil)
        #expect(FuzzyMatch.score("zzz", title: "Timestamp", keywords: ["unix"]) == nil)
        let title = try #require(FuzzyMatch.score("time", title: "Timestamp", keywords: []))
        let keyword = try #require(FuzzyMatch.score("time", title: "Clock", keywords: ["timestamp"]))
        #expect(title > keyword)
    }

    @Test func everyToolHasASymbolAndUniqueName() {
        #expect(Set(Tool.all.map(\.name)).count == Tool.all.count)
        #expect(Tool.all.allSatisfy { !$0.symbol.isEmpty && !$0.summary.isEmpty })
    }
}

@Suite struct FuzzyRankTests {
    let items = ["Open Timestamp", "Copy Unix timestamp", "Copy new UUID", "Open UUID", "Decode JWT from clipboard"]

    @Test func emptyQueryKeepsOrder() {
        #expect(FuzzyMatch.rank(items, query: "", title: { $0 }) == items)
        #expect(FuzzyMatch.rank(items, query: "   ", title: { $0 }) == items)
    }

    @Test func filtersAndSorts() {
        let ranked = FuzzyMatch.rank(items, query: "uuid", title: { $0 })
        #expect(Set(ranked) == ["Copy new UUID", "Open UUID"])
        #expect(FuzzyMatch.rank(items, query: "jwt", title: { $0 }).first == "Decode JWT from clipboard")
        #expect(FuzzyMatch.rank(items, query: "qqq", title: { $0 }).isEmpty)
    }

    @Test func boostAndStableTies() {
        let same = ["Alpha one", "Alpha two"]
        #expect(FuzzyMatch.rank(same, query: "alpha", title: { $0 }) == same)
        #expect(FuzzyMatch.rank(same, query: "alpha", title: { $0 }, boost: { $0 == "Alpha two" ? 100 : 0 }) == ["Alpha two", "Alpha one"])
    }
}
