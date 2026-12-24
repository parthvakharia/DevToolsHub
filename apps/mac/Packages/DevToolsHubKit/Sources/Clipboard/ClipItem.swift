import CryptoKit
import Foundation

/// What the list needs to know about something copied. The copied data itself is in `ClipContent`.
public struct ClipItem: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable { case text, link, image, files }

    public let id: UUID
    public let kind: Kind
    /// The start of the text, the file names, or the image size.
    public let title: String
    /// What search looks through.
    let searchText: String
    /// Identifies the content, so copying the same thing again doesn't add a second entry.
    let digest: String
    public let byteCount: Int
    public let sourceName: String?
    public internal(set) var lastUsed: Date
    public internal(set) var isPinned = false
    /// Missing from entries saved by older versions.
    var savedThumbnail: Bool?

    public var hasThumbnail: Bool { savedThumbnail ?? (kind == .image) }

    /// Where the copied files are. Empty for other kinds.
    public var filePaths: [String] {
        kind == .files ? searchText.split(separator: "\n").map(String.init) : []
    }

    func matches(_ query: String) -> Bool {
        query.split(whereSeparator: \.isWhitespace).allSatisfy {
            searchText.localizedStandardContains($0) || (sourceName ?? "").localizedStandardContains($0)
        }
    }
}

public struct ClipContent: Codable, Equatable, Sendable {
    /// Pasteboard type to data. Text keeps its styled versions too.
    public var data: [String: Data]
    public var files: [URL]

    public static let plainText = "public.utf8-plain-text"
    public static let png = "public.png"
    public static let styledTypes = ["public.rtf", "public.html"]

    public init(data: [String: Data] = [:], files: [URL] = []) {
        self.data = data
        self.files = files
    }

    public init(text: String) { self.init(data: [Self.plainText: Data(text.utf8)]) }

    public var text: String? {
        if !files.isEmpty { return files.map(\.path).joined(separator: "\n") }
        return data[Self.plainText].map { String(decoding: $0, as: UTF8.self) }
    }

    public var byteCount: Int { data.values.reduce(0) { $0 + $1.count } }

    /// Describes the content for the list. Returns nil when there's nothing worth keeping.
    func makeItem(title imageTitle: String? = nil, source: String?, date: Date) -> ClipItem? {
        let kind: ClipItem.Kind
        let title: String
        var search: String
        var hash = SHA256()
        if !files.isEmpty {
            kind = .files
            title = files.map(\.lastPathComponent).joined(separator: ", ")
            search = text ?? ""
            hash.update(data: Data(search.utf8))
        } else if let text {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            kind = Self.isLink(trimmed) ? .link : .text
            title = String(trimmed.prefix(300))
            search = String(trimmed.prefix(20_000))
            hash.update(data: Data(text.utf8))
        } else if let image = data[Self.png] {
            kind = .image
            title = imageTitle ?? "Image"
            search = "image " + title
            hash.update(data: image)
        } else {
            return nil
        }
        let digest = kind.rawValue + hash.finalize().map { String(format: "%02x", $0) }.joined()
        return ClipItem(
            id: UUID(), kind: kind, title: title, searchText: search, digest: digest,
            byteCount: byteCount, sourceName: source, lastUsed: date)
    }

    private static func isLink(_ text: String) -> Bool {
        guard text.count < 2000, !text.contains(where: \.isWhitespace), let url = URL(string: text) else { return false }
        return ["http", "https"].contains(url.scheme?.lowercased()) && url.host() != nil
    }
}
