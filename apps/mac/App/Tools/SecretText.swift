import AppKit
import Clipboard
import SwiftUI

/// Read-only text that's always copied as a secret, even with ⌘C.
struct SecretText: NSViewRepresentable {
    let label: String
    let text: String
    var font = NSFont.monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
    /// Grows to fit all the text instead of scrolling.
    var fitsText = false

    func makeNSView(context: Context) -> NSView {
        let view = SecretTextView(usingTextLayoutManager: false)
        view.isEditable = false
        view.isRichText = false
        view.drawsBackground = false
        view.autoresizingMask = .width
        view.isVerticallyResizable = true
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        view.textContainer?.widthTracksTextView = true
        view.setAccessibilityLabel(label)
        if fitsText {
            view.textContainer?.lineFragmentPadding = 0
            return view
        }
        view.textContainerInset = NSSize(width: 4, height: 8)
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.documentView = view
        return scroll
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let view = textView(in: nsView) else { return }
        view.font = font
        if view.string != text { view.string = text }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSView, context: Context) -> CGSize? {
        guard fitsText, let width = proposal.width, width > 0, width.isFinite else { return nil }
        let size = (text as NSString).boundingRect(
            with: NSSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font])
        return CGSize(width: width, height: size.height.rounded(.up))
    }

    private func textView(in view: NSView) -> NSTextView? {
        view as? NSTextView ?? (view as? NSScrollView)?.documentView as? NSTextView
    }
}

@MainActor
func copySecret(_ text: String) { NSPasteboard.general.writeSecret(text) }
