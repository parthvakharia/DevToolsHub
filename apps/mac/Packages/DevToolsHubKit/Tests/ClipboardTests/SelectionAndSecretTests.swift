import AppKit
import Foundation
import Testing
@testable import Clipboard

@MainActor
@Suite struct ClipSelectionTests {
    /// Keeps nothing on disk.
    private final class NoStore: ClipStoring {
        func loadItems() -> [ClipItem] { [] }
        func save(_ item: ClipItem, content: ClipContent, thumbnail: Data?) {}
        func update(_ item: ClipItem) {}
        func saveThumbnail(_ thumbnail: Data, of id: UUID) {}
        func delete(_ ids: [UUID]) {}
        func content(of id: UUID) -> ClipContent? { nil }
        func thumbnail(of id: UUID) -> Data? { nil }
        func finishWriting() {}
    }

    private let history: ClipboardHistory
    private let selection: ClipSelection

    /// Newest first: e, d, c, b, a.
    init() {
        history = ClipboardHistory(store: NoStore())
        selection = ClipSelection(history: history)
        ["a", "b", "c", "d", "e"].forEach(copy)
    }

    private func copy(_ text: String) {
        history.add(ClipContent(text: text), source: nil, copiedAt: Date().addingTimeInterval(Double(history.items.count)))
    }
    private var titles: [String] { selection.items.map(\.title) }

    @Test func pinningKeepsTheSameItemSelected() {
        selection.move(3)
        #expect(selection.selected?.title == "b")
        selection.togglePin()
        #expect(titles == ["b", "e", "d", "c", "a"])
        #expect(selection.selected?.title == "b")
        #expect(selection.selectedIndex == 0)
        selection.togglePin()
        #expect(titles == ["e", "d", "c", "b", "a"])
        #expect(selection.selectedIndex == 3)
    }

    @Test func deletingAfterPinningDeletesThePinnedItem() {
        selection.move(3)
        selection.togglePin()
        selection.delete()
        #expect(titles == ["e", "d", "c", "a"])
    }

    @Test func pinningTheFirstItemWithoutMovingKeepsIt() {
        selection.togglePin()
        copy("f")
        #expect(titles == ["e", "f", "d", "c", "b", "a"])
        #expect(selection.selected?.title == "e")
    }

    @Test func deletingSelectsTheNextItem() {
        selection.move(1)
        selection.delete()
        #expect(selection.selected?.title == "c")
        selection.move(-2)
        #expect(selection.selected?.title == "a")
        selection.delete()
        #expect(selection.selected?.title == "b")
        for _ in 0..<5 { selection.delete() }
        #expect(selection.selected == nil)
        #expect(selection.selectedIndex == nil)
        selection.move(1)
    }

    @Test func newCopiesDontMoveAChosenItem() {
        copy("f")
        #expect(selection.selected?.title == "f") // Nothing chosen yet.
        selection.move(1)
        copy("g")
        #expect(selection.selected?.title == "e")
        history.delete(history.items.first { $0.title == "e" }!)
        #expect(selection.selected != nil)
    }

    @Test func searchingStartsAtTheTopAndMovingGoesAround() {
        selection.move(-1)
        #expect(selection.selected?.title == "a")
        selection.move(1)
        #expect(selection.selected?.title == "e")
        selection.move(2)
        selection.query = "d"
        #expect(selection.selected?.title == "d")
        selection.query = ""
        #expect(selection.selectedIndex == 0)
    }
}

/// Uses private pasteboards, so the real clipboard is never touched.
@MainActor
@Suite struct SecretTests {
    let pasteboard = NSPasteboard.withUniqueName()

    @Test func historySkipsSecrets() {
        pasteboard.writeSecret("hunter2")
        #expect(pasteboard.string(forType: .string) == "hunter2")
        #expect(!PasteboardReader.shouldKeep(pasteboard))
        // The mark must not stick to what's copied next.
        pasteboard.clearContents()
        pasteboard.setString("ordinary", forType: .string)
        #expect(PasteboardReader.shouldKeep(pasteboard))
    }

    @Test func copyingASelectionMarksItAsSecret() {
        let view = SecretTextView(usingTextLayoutManager: false)
        view.target = pasteboard
        view.string = "pa$$wörd-123"
        view.setSelectedRange(NSRange(location: 0, length: 8))
        view.copy(nil)
        #expect(pasteboard.string(forType: .string) == "pa$$wörd")
        #expect(!PasteboardReader.shouldKeep(pasteboard))
    }

    @Test func copyingNothingLeavesTheClipboardAlone() {
        pasteboard.clearContents()
        pasteboard.setString("before", forType: .string)
        let view = SecretTextView(usingTextLayoutManager: false)
        view.target = pasteboard
        view.string = "secret"
        view.setSelectedRange(NSRange(location: 0, length: 0))
        view.copy(nil)
        #expect(pasteboard.string(forType: .string) == "before")
    }

    /// Dragging and the Services menu use these, and they'd leave out the mark.
    @Test func secretsCantLeaveUnmarked() {
        pasteboard.clearContents()
        let view = SecretTextView(usingTextLayoutManager: false)
        view.string = "secret"
        view.selectAll(nil)
        #expect(view.writablePasteboardTypes.isEmpty)
        _ = view.writeSelection(to: pasteboard, types: view.writablePasteboardTypes)
        #expect(pasteboard.string(forType: .string) == nil)
        #expect(view.validRequestor(forSendType: .string, returnType: nil) == nil)
    }

    @Test func copyStaysAvailable() {
        let view = SecretTextView(usingTextLayoutManager: false)
        view.isEditable = false
        view.string = "secret"
        let item = NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        view.selectAll(nil)
        #expect(view.validateUserInterfaceItem(item))
    }
}

@Suite struct PrivateClipboardTests {
    @MainActor @Test func spotsSecretsAndRemoteContent() {
        let board = NSPasteboard(name: NSPasteboard.Name("test-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        board.clearContents()
        board.setString("hello", forType: .string)
        #expect(!PasteboardReader.isPrivateOrRemote(board))
        board.clearContents()
        board.setString("secret", forType: .string)
        board.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        #expect(PasteboardReader.isPrivateOrRemote(board))
        board.clearContents()
        board.setString("x", forType: NSPasteboard.PasteboardType("com.apple.is-remote-clipboard"))
        #expect(PasteboardReader.isPrivateOrRemote(board))
    }
}
