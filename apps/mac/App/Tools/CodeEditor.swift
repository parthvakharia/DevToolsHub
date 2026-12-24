import AppKit
import DevTools
import SwiftUI

/// A box for code. Large text is shown in a fast read-only view, because editing it would freeze the app.
struct CodeEditor: View {
    @Binding var text: String
    var isEditable = true
    let label: String
    var find: FindHighlight
    @State private var isLoading = false
    @State private var problem: String?
    /// What was here before a paste that made the text too large to edit.
    @State private var beforePaste: String?

    init(_ label: String, text: Binding<String>, find: FindHighlight = FindHighlight()) {
        self.find = find
        self.label = label
        _text = text
    }

    /// A read-only box that still allows selecting and copying.
    init(_ label: String, output: String, find: FindHighlight = FindHighlight()) {
        self.find = find
        self.label = label
        _text = .constant(output)
        isEditable = false
    }

    var body: some View {
        let isLarge = TextBytes(text).isLarge
        Group {
            if isLarge {
                VStack(spacing: 0) {
                    LargeTextView(label: label, text: text, find: find, onFile: isEditable ? { load($0) } : nil)
                    if isEditable { sizeBar }
                }
            } else {
                SmallTextEditor(label: label, text: $text, isEditable: isEditable, find: find, onFile: { load($0) }, onLargePaste: insert)
            }
        }
        .onChange(of: isLarge) { if !isLarge { beforePaste = nil } }
        .overlay { if isLoading { ProgressView().controlSize(.small) } }
        .alert("Couldn’t open the file", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK") {}
        } message: {
            Text(problem ?? "")
        }
    }

    @ViewBuilder private var sizeBar: some View {
        let size = text.utf8.count.formatted(.byteCount(style: .file))
        Divider()
        HStack {
            Text("\(size), too large to edit here").foregroundStyle(.secondary)
            Spacer()
            if let beforePaste { Button("Undo Paste") { text = beforePaste } }
            Button("Clear") { text = "" }
        }
        .font(.callout)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
    }

    private func insert(_ pasted: String, _ old: String, _ range: NSRange) {
        isLoading = true
        Task {
            if let joined = try? await inBackground({
                range.location == 0 && range.length == (old as NSString).length
                    ? pasted : (old as NSString).replacingCharacters(in: range, with: pasted)
            }) {
                beforePaste = TextBytes(joined).isLarge ? old : nil
                text = joined
            }
            isLoading = false
        }
    }

    private func load(_ url: URL) {
        isLoading = true
        Task {
            do { await replace(with: try await TextFile.read(url)) { text = $0 } } catch { problem = error.localizedDescription }
            isLoading = false
        }
    }
}

/// SwiftUI's own editor can turn "quotes" into “quotes”, which breaks JSON.
private struct SmallTextEditor: NSViewRepresentable {
    let label: String
    @Binding var text: String
    let isEditable: Bool
    let find: FindHighlight
    let onFile: (URL) -> Void
    let onLargePaste: (_ pasted: String, _ old: String, _ range: NSRange) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        // The older layout system: the newer one takes seconds to show a line of a few hundred KB.
        let view = EditorTextView(usingTextLayoutManager: false)
        view.layoutManager?.allowsNonContiguousLayout = true
        view.autoresizingMask = .width
        view.isVerticallyResizable = true
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        view.textContainer?.widthTracksTextView = true
        view.delegate = context.coordinator
        view.isRichText = false
        view.allowsUndo = isEditable
        view.usesFindBar = true
        view.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        view.textContainerInset = NSSize(width: 4, height: 8)
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isAutomaticLinkDetectionEnabled = false
        view.isAutomaticDataDetectionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.isGrammarCheckingEnabled = false
        view.setAccessibilityLabel(label)
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        scroll.documentView = view
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        guard let view = scroll.documentView as? EditorTextView else { return }
        view.isEditable = isEditable
        view.onLargePaste = { [weak coordinator] in coordinator?.parent.onLargePaste($0, $1, $2) }
        view.onFile = { [weak coordinator] in coordinator?.parent.onFile($0) }
        // Comparing with `view.string` would convert all of it each time.
        // SwiftUI can also pass large text here just before it replaces this view with the other one.
        if !TextBytes(text).isLarge, coordinator.shown != text {
            coordinator.shown = text
            view.string = text
            view.undoManager?.removeAllActions(withTarget: view.textStorage as Any)
        }
        coordinator.highlight(find, in: view)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: SmallTextEditor
        var shown = ""
        private var highlighted = FindHighlight()
        init(_ parent: SmallTextEditor) { self.parent = parent }

        func highlight(_ find: FindHighlight, in view: NSTextView) {
            guard find != highlighted, let layout = view.layoutManager, find.current.map({ $0.upperBound <= shown.utf8.count }) ?? true
            else { return }
            let jumps = find.jump != highlighted.jump
            highlighted = find
            layout.removeTemporaryAttribute(.backgroundColor, forCharacterRange: NSRange(location: 0, length: (view.string as NSString).length))
            let source = TextBytes(shown)
            for match in TextSearch.ranges(of: find.query, in: source, touching: 0..<source.count) {
                layout.addTemporaryAttribute(
                    .backgroundColor, value: FindColor.match, forCharacterRange: NSRange(shown.range(ofBytes: match), in: shown))
            }
            guard let current = find.current else { return }
            let range = NSRange(shown.range(ofBytes: current), in: shown)
            layout.addTemporaryAttribute(.backgroundColor, value: FindColor.current, forCharacterRange: range)
            if jumps { view.scrollRangeToVisible(range) }
        }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            var text = view.string
            text.makeContiguousUTF8()
            shown = text
            parent.text = text
        }
    }
}

/// Hands over dropped files, and pastes too large to edit, instead of inserting them.
private final class EditorTextView: NSTextView {
    var onLargePaste: ((String, String, NSRange) -> Void)?
    /// Smaller pastes can't make the text too large to edit, unless there was already a lot.
    private static let largePaste = 100_000
    var onFile: ((URL) -> Void)?

    override func readSelection(from pasteboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        // Anything that stays editable is inserted as usual, so ⌘Z works.
        if isEditable, let data = pasteboard.data(forType: .string), data.count > Self.largePaste {
            let pasted = String(decoding: data, as: UTF8.self), old = string, range = selectedRange()
            let kept = (old as NSString).length - range.length
            if TextBytes(pasted).isLarge || data.count + kept > TextBytes.largeText {
                onLargePaste?(pasted, old, range)
                return true
            }
        }
        return super.readSelection(from: pasteboard, type: type)
    }

    override var acceptableDragTypes: [NSPasteboard.PasteboardType] { super.acceptableDragTypes + [.fileURL] }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        isEditable && droppedFile(sender) != nil ? .copy : super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        isEditable && droppedFile(sender) != nil ? .copy : super.draggingUpdated(sender)
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        guard isEditable, let file = droppedFile(sender) else { return super.performDragOperation(sender) }
        onFile?(file)
        return true
    }
}
