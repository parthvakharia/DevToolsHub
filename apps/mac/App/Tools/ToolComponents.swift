import AppKit
import DevTools
import SwiftUI

/// A titled box with optional buttons on the right.
struct Pane<Content: View, Actions: View>: View {
    let title: String
    @ViewBuilder let content: Content
    @ViewBuilder let actions: Actions

    init(
        _ title: String, @ViewBuilder content: () -> Content,
        @ViewBuilder actions: () -> Actions = { EmptyView() }
    ) {
        self.title = title
        self.content = content()
        self.actions = actions()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                actions
            }
            .frame(minHeight: 24)
            content
                .background(Color(nsColor: .textBackgroundColor))
                .clipShape(.rect(cornerRadius: 8))
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.separator) }
        }
    }
}

/// Copies text and briefly confirms it.
struct CopyButton: View {
    let text: String
    var isSecret = false
    @State private var copied = false

    var body: some View {
        Button(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc") {
            if isSecret {
                copy(text, isSecret: true)
                copied = true
            } else {
                Task {
                    await copyInBackground(text)
                    copied = true
                }
            }
        }
        .disabled(text.isEmpty)
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(1.5))
            copied = false
        }
    }
}

@MainActor
func copy(_ text: String, isSecret: Bool = false) {
    if isSecret { return copySecret(text) }
    let pasteboard = NSPasteboard.general
    pasteboard.clearContents()
    pasteboard.setString(text, forType: .string)
}

/// Prepares large text away from the main thread before copying it.
@MainActor
func copyInBackground(_ text: String) async {
    guard let data = try? await inBackground({ Data(text.utf8) }) else { return }
    let pasteboard = NSPasteboard.general
    pasteboard.clearContents()
    pasteboard.setData(data, forType: .string)
}

/// Replaces a tool's text. SwiftUI compares the old and new text many times, which takes seconds when
/// both are large and nearly the same, so this removes the old text first.
@MainActor
func replace(with text: String, _ set: (String) -> Void) async {
    if TextBytes(text).isLarge {
        set("")
        try? await Task.sleep(for: .milliseconds(20)) // Lets SwiftUI draw once.
    }
    set(text)
}

struct PasteButton: View {
    let action: (String) -> Void
    @State private var isPasting = false
    init(action: @escaping (String) -> Void) { self.action = action }

    var body: some View {
        Button("Paste") {
            let pasteboard = NSPasteboard.general
            guard let data = pasteboard.data(forType: .string) else {
                if let text = pasteboard.string(forType: .string) { action(text) }
                return
            }
            isPasting = true
            Task {
                if let text = try? await inBackground({ String(decoding: data, as: UTF8.self) }) {
                    await replace(with: text, action)
                }
                isPasting = false
            }
        }
        .disabled(isPasting)
    }
}

/// Opens a text file. Better than pasting for very large text.
struct OpenFileButton: View {
    let action: (String) -> Void
    @State private var isOpening = false
    @State private var problem: String?
    init(action: @escaping (String) -> Void) { self.action = action }

    var body: some View {
        if isOpening { ProgressView().controlSize(.small) }
        Button("Open…") {
            let panel = NSOpenPanel()
            guard panel.runModal() == .OK, let url = panel.url else { return }
            isOpening = true
            Task {
                do { await replace(with: try await TextFile.read(url), action) } catch { problem = error.localizedDescription }
                isOpening = false
            }
        }
        .disabled(isOpening)
        .alert("Couldn’t open the file", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
        } message: {
            Text(problem ?? "")
        }
    }
}

struct SaveButton: View {
    let text: String
    let fileName: String
    @State private var isSaving = false
    @State private var problem: String?

    var body: some View {
        Button("Save…") {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = fileName
            guard panel.runModal() == .OK, let url = panel.url else { return }
            isSaving = true
            Task {
                do { try await TextFile.write(text, to: url) } catch { problem = error.localizedDescription }
                isSaving = false
            }
        }
        .disabled(text.isEmpty || isSaving)
        .alert("Couldn’t save the file", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
        } message: {
            Text(problem ?? "")
        }
    }
}

/// Covers a result that's still being worked out.
struct WorkingOverlay: View {
    let cancel: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            ProgressView()
            Button("Cancel", action: cancel)
        }
        .padding(16)
        .background(.regularMaterial, in: .rect(cornerRadius: 10))
    }
}

struct ErrorLabel: View {
    let message: String
    init(_ message: String) { self.message = message }

    var body: some View {
        Label(message, systemImage: "exclamationmark.triangle.fill")
            .foregroundStyle(.orange)
            .textSelection(.enabled)
            // Don't use fixedSize here: at the narrow widths SwiftUI tries while measuring, the text becomes
            // very tall and pushes the rest out of the window.
            .lineLimit(5)
            .layoutPriority(1)
            .help(message)
    }
}
