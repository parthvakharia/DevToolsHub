import Foundation

/// Where history is kept. A protocol so tests can stay in memory.
public protocol ClipStoring: Sendable {
    func loadItems() -> [ClipItem]
    func save(_ item: ClipItem, content: ClipContent, thumbnail: Data?)
    func update(_ item: ClipItem)
    func saveThumbnail(_ thumbnail: Data, of id: UUID)
    func delete(_ ids: [UUID])
    func content(of id: UUID) -> ClipContent?
    func thumbnail(of id: UUID) -> Data?
    /// Returns once everything so far is saved.
    func finishWriting()
}

/// Three files per entry, readable only by this user and left out of Time Machine:
/// `.item` (details), `.content` (the copied data) and `.thumbnail` (images only).
public final class DiskClipStore: ClipStoring {
    private let folder: URL
    /// Writes happen in order and off the main thread. Reads wait for writes before them.
    private let queue = DispatchQueue(label: "ClipStore", qos: .userInitiated)

    public init(folder: URL) {
        self.folder = folder
        queue.async {
            try? FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            var url = folder
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? url.setResourceValues(values)
        }
    }

    public func loadItems() -> [ClipItem] {
        queue.sync {
            let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            let items = files.filter { $0.pathExtension == "item" }.compactMap { url in
                (try? Data(contentsOf: url)).flatMap { try? PropertyListDecoder().decode([ClipItem].self, from: $0).first }
            }
            // Remove leftovers from a crash or from a damaged entry.
            let known = Set(items.map(\.id.uuidString))
            for url in files where !known.contains(url.deletingPathExtension().lastPathComponent) {
                try? FileManager.default.removeItem(at: url)
            }
            return items
        }
    }

    public func save(_ item: ClipItem, content: ClipContent, thumbnail: Data?) {
        queue.async { [self] in
            write(content, item.id, "content")
            if let thumbnail { write(thumbnail, item.id, "thumbnail") }
            write(item, item.id, "item") // Last, so an entry never appears without its content.
        }
    }

    public func update(_ item: ClipItem) {
        queue.async { [self] in write(item, item.id, "item") }
    }

    public func saveThumbnail(_ thumbnail: Data, of id: UUID) {
        queue.async { [self] in write(thumbnail, id, "thumbnail") }
    }

    public func delete(_ ids: [UUID]) {
        queue.async { [self] in
            for id in ids {
                for type in ["item", "content", "thumbnail"] { try? FileManager.default.removeItem(at: url(id, type)) }
            }
        }
    }

    public func content(of id: UUID) -> ClipContent? { read(id, "content") }
    public func thumbnail(of id: UUID) -> Data? { read(id, "thumbnail") }

    public func finishWriting() { queue.sync {} }

    private func url(_ id: UUID, _ type: String) -> URL {
        folder.appending(path: "\(id.uuidString).\(type)", directoryHint: .notDirectory)
    }

    private func write(_ value: some Encodable, _ id: UUID, _ type: String) {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        // In an array because a property list can't be a single bare value.
        guard let data = try? encoder.encode([value]) else { return }
        let url = url(id, type)
        try? data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private func read<Value: Decodable>(_ id: UUID, _ type: String) -> Value? {
        queue.sync {
            (try? Data(contentsOf: url(id, type))).flatMap { try? PropertyListDecoder().decode([Value].self, from: $0).first }
        }
    }
}
