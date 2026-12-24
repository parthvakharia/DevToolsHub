import Foundation
import Observation

public struct ClipLimits: Equatable, Sendable {
    public var maxItems = 200
    /// Days to keep unpinned entries, or 0 for no limit.
    public var maxDays = 30
    public static let maxItemBytes = 20_000_000
    static let maxTotalBytes = 500_000_000

    public init() {}
}

/// The list of copied things, newest first. Pinned entries never expire.
@MainActor
@Observable
public final class ClipboardHistory {
    public private(set) var items: [ClipItem] = []
    public var limits: ClipLimits { didSet { if limits != oldValue { prune() } } }

    @ObservationIgnored private let store: any ClipStoring
    @ObservationIgnored private let now: () -> Date

    public init(store: any ClipStoring, limits: ClipLimits = ClipLimits(), now: @escaping () -> Date = Date.init) {
        self.store = store
        self.limits = limits
        self.now = now
        items = store.loadItems()
        sort()
        prune()
    }

    /// Pinned first, then most recently used.
    public func search(_ query: String) -> [ClipItem] {
        let found = items.filter { $0.matches(query) }
        return found.filter(\.isPinned) + found.filter { !$0.isPinned }
    }

    public func add(
        _ content: ClipContent, title: String? = nil, thumbnail: Data? = nil, source: String?, copiedAt: Date? = nil
    ) {
        guard content.byteCount <= ClipLimits.maxItemBytes,
              var item = content.makeItem(title: title, source: source, date: copiedAt ?? now())
        else { return }
        item.savedThumbnail = thumbnail != nil
        if let existing = items.first(where: { $0.digest == item.digest }) {
            let newThumbnail = existing.hasThumbnail ? nil : thumbnail
            if let newThumbnail { store.saveThumbnail(newThumbnail, of: existing.id) }
            change(existing.id) {
                $0.lastUsed = max($0.lastUsed, item.lastUsed)
                if newThumbnail != nil { $0.savedThumbnail = true }
            }
        } else {
            items.append(item)
            store.save(item, content: content, thumbnail: thumbnail)
        }
        sort()
        prune()
    }

    public func content(of item: ClipItem) -> ClipContent? { store.content(of: item.id) }
    public func thumbnail(of item: ClipItem) -> Data? { store.thumbnail(of: item.id) }

    public func markUsed(_ item: ClipItem) {
        change(item.id) { $0.lastUsed = now() }
        sort()
    }

    public func togglePin(_ item: ClipItem) {
        change(item.id) { $0.isPinned.toggle() }
        prune()
    }

    public func delete(_ item: ClipItem) { remove { $0.id == item.id } }

    public func clear(includingPinned: Bool) { remove { includingPinned || !$0.isPinned } }

    /// Applies the limits. Called after changes and now and then while the app runs.
    public func prune() {
        let oldest = limits.maxDays > 0 ? now().addingTimeInterval(-Double(limits.maxDays) * 86_400) : .distantPast
        var count = 0
        var bytes = items.filter(\.isPinned).reduce(0) { $0 + $1.byteCount }
        var expired = Set<UUID>()
        for item in items where !item.isPinned {
            count += 1
            bytes += item.byteCount
            if count > limits.maxItems || item.lastUsed < oldest || bytes > ClipLimits.maxTotalBytes {
                expired.insert(item.id)
            }
        }
        remove { expired.contains($0.id) }
    }

    /// Call before the app quits, so the last copy isn't lost.
    public func finishWriting() { store.finishWriting() }

    private func sort() { items.sort { $0.lastUsed > $1.lastUsed } }

    private func change(_ id: UUID, _ edit: (inout ClipItem) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        edit(&items[index])
        store.update(items[index])
    }

    private func remove(where shouldRemove: (ClipItem) -> Bool) {
        let ids = items.filter(shouldRemove).map(\.id)
        guard !ids.isEmpty else { return }
        items.removeAll(where: shouldRemove)
        store.delete(ids)
    }
}
