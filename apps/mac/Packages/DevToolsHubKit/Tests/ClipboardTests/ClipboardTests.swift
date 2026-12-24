import AppKit
import Foundation
import Testing
@testable import Clipboard

@MainActor
@Suite struct ClipboardHistoryTests {
    let folder = FileManager.default.temporaryDirectory.appending(path: "clips-\(UUID().uuidString)")
    final class Clock { var date = Date(timeIntervalSince1970: 1_000_000) }
    let clock = Clock()

    func makeHistory(_ limits: ClipLimits = ClipLimits()) -> ClipboardHistory {
        ClipboardHistory(store: DiskClipStore(folder: folder), limits: limits) { [clock] in clock.date }
    }

    /// Quits properly, then opens the saved history again.
    func relaunch(_ history: ClipboardHistory, _ limits: ClipLimits = ClipLimits()) -> ClipboardHistory {
        history.finishWriting()
        return makeHistory(limits)
    }

    func copy(_ text: String, to history: ClipboardHistory) {
        clock.date += 1
        history.add(ClipContent(text: text), source: "Notes")
    }

    @Test func survivesRelaunch() throws {
        let history = makeHistory()
        var content = ClipContent(text: "hello")
        content.data["public.rtf"] = Data("rtf".utf8)
        history.add(content, thumbnail: Data([1, 2]), source: "Notes")
        history.togglePin(history.items[0])
        let reopened = relaunch(history)
        let item = try #require(reopened.items.first)
        #expect(item.title == "hello")
        #expect(item.isPinned)
        #expect(reopened.content(of: item) == content)
        #expect(reopened.thumbnail(of: item) == Data([1, 2]))
    }

    @Test func repeatedCopiesMoveToTheTop() {
        let history = makeHistory()
        ["a", "b", "a"].forEach { copy($0, to: history) }
        #expect(history.items.map(\.title) == ["a", "b"])
        clock.date += 1
        history.markUsed(history.items[1])
        #expect(history.items.map(\.title) == ["b", "a"])
    }

    @Test func limitsSparePinnedItems() {
        var limits = ClipLimits()
        limits.maxItems = 2
        let history = makeHistory(limits)
        copy("pinned", to: history)
        history.togglePin(history.items[0])
        ["a", "b", "c"].forEach { copy($0, to: history) }
        #expect(history.items.map(\.title) == ["c", "b", "pinned"])
        clock.date += 31 * 86_400
        history.prune()
        #expect(history.items.map(\.title) == ["pinned"])
        #expect(relaunch(history, limits).items.count == 1)
        history.clear(includingPinned: true)
        #expect(relaunch(history, limits).items.isEmpty)
    }

    @Test func searchFindsEveryWordAndPutsPinsFirst() {
        let history = makeHistory()
        ["Café menu", "cafe list", "other"].forEach { copy($0, to: history) }
        history.togglePin(history.items[2])
        #expect(history.search("cafe").map(\.title) == ["Café menu", "cafe list"])
        #expect(history.search("list cafe").map(\.title) == ["cafe list"])
        #expect(history.search("notes").count == 3)
        #expect(history.search("").count == 3)
    }

    @Test func copyingAFileAgainAddsAMissingThumbnail() {
        let history = makeHistory()
        let content = ClipContent(files: [URL(filePath: "/tmp/a.png")])
        history.add(content, source: nil)
        #expect(!history.items[0].hasThumbnail)
        history.add(content, thumbnail: Data([1]), source: nil)
        #expect(history.items.count == 1)
        #expect(history.items[0].hasThumbnail)
        #expect(history.thumbnail(of: history.items[0]) == Data([1]))
    }

    @Test func recognizesKindsAndSkipsBlanks() {
        let history = makeHistory()
        copy("  \n", to: history)
        #expect(history.items.isEmpty)
        copy("https://example.com/a?b=c", to: history)
        #expect(history.items[0].kind == .link)
        copy("see https://example.com", to: history)
        #expect(history.items[0].kind == .text)
        clock.date += 1
        history.add(ClipContent(files: [URL(filePath: "/tmp/a.txt"), URL(filePath: "/tmp/b.txt")]), source: nil)
        #expect(history.items[0].kind == .files)
        #expect(history.items[0].title == "a.txt, b.txt")
    }
}

@Suite struct FileIconTests {
    @Test func picksIconsByNameThenLongestEnding() throws {
        let icons = try #require(FileIcons.shared)
        #expect(icons.iconName(for: "Main.SWIFT") == "swift")
        #expect(icons.iconName(for: "Dockerfile") == "docker")
        #expect(icons.iconName(for: "app.test.ts") != icons.iconName(for: "app.ts"))
        #expect(icons.iconName(for: "my.notes.py") == "python")
        #expect(icons.iconName(for: "mystery.zzz") == "file")
        #expect(icons.iconName(for: "Sources.swift", isFolder: true) == "folder")
    }

    @Test func everyRuleHasAnIcon() throws {
        let icons = try #require(FileIcons.shared)
        let used = Set(icons.extensions.values).union(icons.names.values).union([icons.file, icons.folder])
        #expect(used.allSatisfy { icons.svg(named: $0) != nil })
    }
}

/// Uses private pasteboards, so the real clipboard is never touched.
@MainActor
@Suite struct PasteboardReaderTests {
    let pasteboard = NSPasteboard.withUniqueName()

    @Test func skipsPasswords() {
        pasteboard.clearContents()
        pasteboard.setString("secret", forType: .string)
        #expect(PasteboardReader.shouldKeep(pasteboard))
        pasteboard.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        #expect(!PasteboardReader.shouldKeep(pasteboard))
    }

    @Test func textRoundTripsWithAndWithoutStyle() throws {
        var content = ClipContent(text: "hi")
        content.data["public.html"] = Data("<b>hi</b>".utf8)
        PasteboardReader.write(content, to: pasteboard, plainText: false)
        guard case .content(let read) = PasteboardReader.read(pasteboard) else { Issue.record("Nothing read"); return }
        #expect(read == content)
        PasteboardReader.write(content, to: pasteboard, plainText: true)
        #expect(pasteboard.string(forType: .string) == "hi")
        #expect(pasteboard.data(forType: .html) == nil)
    }

    @Test func filesRoundTrip() {
        let content = ClipContent(files: [URL(filePath: "/tmp/a.txt"), URL(filePath: "/tmp/b.txt")])
        PasteboardReader.write(content, to: pasteboard, plainText: false)
        guard case .content(let read) = PasteboardReader.read(pasteboard) else { Issue.record("Nothing read"); return }
        #expect(read.files.map(\.path) == ["/tmp/a.txt", "/tmp/b.txt"])
    }

    @Test func convertsImages() throws {
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 640, pixelsHigh: 400, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let tiff = try #require(bitmap.tiffRepresentation)
        let image = try #require(PasteboardReader.processImage(tiff))
        #expect(image.title == "640 × 400")
        #expect(image.content.data[ClipContent.png]?.starts(with: [0x89, 0x50, 0x4E, 0x47]) == true)
        #expect(image.thumbnail != nil)
        #expect(PasteboardReader.processImage(Data("no".utf8)) == nil)
    }
}
