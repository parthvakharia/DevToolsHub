import Foundation

/// Scores how well a typed query matches a title, for the command palette.
public enum FuzzyMatch {
    /// Nil when the letters of the query don't all appear in order. Higher is better.
    /// Matches at the start of the title or of a word, and runs of letters in a row, count more.
    public static func score(_ query: String, in title: String) -> Int? {
        let query = normalize(query).filter { !$0.isWhitespace }
        guard !query.isEmpty else { return 0 }
        let title = normalize(title)
        let target = Array(title)
        var score = 0
        var position = 0
        var previousMatch = -2
        for character in query {
            guard let found = target[position...].firstIndex(of: character) else { return nil }
            let atWordStart = found == 0 || !(target[found - 1].isLetter || target[found - 1].isNumber)
            score += 1
            if atWordStart { score += 8 }
            if found == previousMatch + 1 { score += 5 }
            if found == 0 { score += 10 }
            previousMatch = found
            position = found + 1
        }
        if title.hasPrefix(query) { score += 20 }
        // Shorter titles win a tie.
        score -= target.count / 8
        return score
    }

    /// The best score over a title and its keywords. Keywords count a little less than the title.
    public static func score(_ query: String, title: String, keywords: [String]) -> Int? {
        let titleScore = score(query, in: title)
        let keywordScore = keywords.compactMap { score(query, in: $0) }.max().map { $0 - 4 }
        switch (titleScore, keywordScore) {
        case let (a?, b?): return max(a, b)
        case let (a?, nil): return a
        case let (nil, b?): return b
        case (nil, nil): return nil
        }
    }

    private static func normalize(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}

extension FuzzyMatch {
    /// The items that match, best first. Ties keep their original order. With no query, all items in order.
    public static func rank<Item>(
        _ items: [Item], query: String, title: (Item) -> String, keywords: (Item) -> [String] = { _ in [] },
        boost: (Item) -> Int = { _ in 0 }
    ) -> [Item] {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return items }
        return items.enumerated()
            .compactMap { index, item in
                score(query, title: title(item), keywords: keywords(item)).map { (item, $0 + boost(item), index) }
            }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.2 < $1.2 }
            .map(\.0)
    }
}
