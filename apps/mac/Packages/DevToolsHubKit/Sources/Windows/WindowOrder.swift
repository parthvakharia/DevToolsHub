import CoreGraphics

/// Decides the order of windows in the switcher, most recently used first.
enum WindowOrder {
    /// - Parameters:
    ///   - onScreen: visible windows, front to back. macOS keeps this in the order they were used.
    ///   - elsewhere: windows on other desktops, placed among the visible ones using `history`.
    ///   - tucked: minimized windows and windows of hidden apps, which always go last.
    ///   - history: windows we've seen in use, latest first.
    ///   - current: the window in use now, which always goes first.
    static func sort(
        onScreen: [CGWindowID], elsewhere: [CGWindowID], tucked: [CGWindowID],
        history: [CGWindowID], current: CGWindowID?
    ) -> [CGWindowID] {
        let ranks = Dictionary(zip(history, history.indices), uniquingKeysWith: min)
        func rank(_ id: CGWindowID) -> Int { ranks[id] ?? .max }
        func byRank(_ ids: [CGWindowID]) -> [CGWindowID] {
            ids.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
        }

        var result = onScreen
        if let current, let index = result.firstIndex(of: current) {
            result.remove(at: index)
            result.insert(current, at: 0)
        }
        let start = current != nil && result.first == current ? 1 : 0
        for id in byRank(elsewhere) {
            let index = result.indices.dropFirst(start).first { rank(result[$0]) > rank(id) }
            result.insert(id, at: index ?? result.endIndex)
        }
        return result + byRank(tucked)
    }
}
