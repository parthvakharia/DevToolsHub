/// Which window is highlighted.
public struct SwitcherSelection: Equatable, Sendable {
    public private(set) var index: Int
    public private(set) var count: Int

    public init(count: Int, start: Int = 0) {
        self.count = count
        index = max(0, min(start, count - 1))
    }

    /// Goes around at either end, unless `wraps` is off.
    public mutating func step(_ amount: Int, wraps: Bool = true) {
        guard count > 0 else { return }
        let target = index + amount
        index = wraps ? (target % count + count) % count : max(0, min(target, count - 1))
    }

    /// Moves between rows, and stays put at the top and bottom.
    public mutating func stepRow(_ rows: Int, columns: Int) {
        let target = index + rows * columns
        if (0..<count).contains(target) {
            index = target
        } else if rows > 0, index / columns < (count - 1) / columns {
            index = count - 1 // The last row is shorter.
        }
    }

    public mutating func select(_ newIndex: Int) {
        if (0..<count).contains(newIndex) { index = newIndex }
    }

    public mutating func resize(to newCount: Int) {
        count = newCount
        index = max(0, min(index, newCount - 1))
    }
}
