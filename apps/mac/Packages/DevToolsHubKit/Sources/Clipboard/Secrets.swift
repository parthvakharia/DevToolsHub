import AppKit

extension NSPasteboard {
    /// Keeps the text off Universal Clipboard and marks it so clipboard managers, including this app's
    /// own history, skip it.
    public func writeSecret(_ text: String) {
        prepareForNewContents(with: .currentHostOnly)
        setString(text, forType: .string)
        setString("", forType: PasteboardType("org.nspasteboard.ConcealedType"))
    }
}

/// Shows a password or token. Selecting part of it and pressing ⌘C copies it as a secret.
public final class SecretTextView: NSTextView {
    /// Replaced in tests, so they don't touch the real clipboard.
    var target = NSPasteboard.general

    public override func copy(_ sender: Any?) {
        let range = selectedRange()
        guard range.length > 0 else { return }
        target.writeSecret((string as NSString).substring(with: range))
    }

    /// Dragging and the Services menu would pass the text on without the mark.
    public override var writablePasteboardTypes: [NSPasteboard.PasteboardType] { [] }
    public override func dragSelection(with event: NSEvent, offset mouseOffset: NSSize, slideBack: Bool) -> Bool { false }
}
