import Foundation
import Observation

/// What's typed and selected in the clipboard pop-up.
@MainActor
@Observable
public final class ClipSelection {
    public var query = "" { didSet { if query != oldValue { select(nil, at: 0) } } }
    public let history: ClipboardHistory

    /// The chosen item, so the selection follows it when the list changes order. Nil until someone
    /// chooses one: the first item is selected then, even when something new is copied.
    private var chosen: UUID?
    /// Where the selection was, for when the chosen item is gone.
    private var lastIndex = 0

    public init(history: ClipboardHistory) { self.history = history }

    public var items: [ClipItem] { history.search(query) }
    public var selected: ClipItem? { selection(in: items)?.item }
    public var selectedIndex: Int? { selection(in: items)?.index }

    private func selection(in items: [ClipItem]) -> (index: Int, item: ClipItem)? {
        guard !items.isEmpty else { return nil }
        let index = items.firstIndex { $0.id == chosen } ?? min(lastIndex, items.count - 1)
        return (index, items[index])
    }

    private func select(_ item: ClipItem?, at index: Int) {
        chosen = item?.id
        lastIndex = index
    }

    /// Goes around at either end.
    public func move(_ step: Int) {
        let items = items
        guard let current = selection(in: items) else { return }
        let index = (current.index + step + items.count) % items.count
        select(items[index], at: index)
    }

    /// Pinning moves the item to another place in the list. The selection goes with it.
    public func togglePin() {
        guard let current = selection(in: items) else { return }
        history.togglePin(current.item)
        select(current.item, at: items.firstIndex { $0.id == current.item.id } ?? current.index)
    }

    /// Selects the item that takes the deleted one's place.
    public func delete() {
        guard let current = selection(in: items) else { return }
        history.delete(current.item)
        let items = items
        let index = max(0, min(current.index, items.count - 1))
        select(items.isEmpty ? nil : items[index], at: index)
    }
}
