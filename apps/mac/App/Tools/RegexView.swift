import AppKit
import DevTools
import Observation
import SwiftUI

@MainActor
@Observable
final class RegexModel {
    var pattern = UserDefaults.standard.string(forKey: "regex.pattern") ?? #"(?<user>[\w.+-]+)@(?<domain>[\w-]+\.[\w.]+)"# {
        didSet { if pattern != oldValue { UserDefaults.standard.set(pattern, forKey: "regex.pattern"); update() } }
    }
    var text = "Write to support@example.com or sales@example.org." { didSet { if text != oldValue { update() } } }
    var options: RegexTester.Options = [] { didSet { if options != oldValue { update() } } }
    var replaces = false { didSet { if replaces != oldValue { update() } } }
    var replacement = "${user} at ${domain}" { didSet { if replacement != oldValue { update() } } }
    private(set) var result: RegexTester.Result?
    private(set) var message: String?
    private(set) var isWorking = false
    @ObservationIgnored private var work: Task<Void, Never>?

    init() { update() }

    func binding(_ option: RegexTester.Options) -> Binding<Bool> {
        Binding { self.options.contains(option) } set: { on in
            if on { self.options.insert(option) } else { self.options.remove(option) }
        }
    }

    func update() {
        work?.cancel()
        guard !pattern.isEmpty else {
            result = nil
            message = nil
            isWorking = false
            return
        }
        let tester = RegexTester(pattern: pattern, options: options)
        let text = text, replacement = replaces ? replacement : nil
        // Compile right away, so a typo shows at once.
        do { _ = try tester.compile() } catch {
            result = nil
            message = error.localizedDescription
            isWorking = false
            return
        }
        work = Task {
            // Waits for a pause in typing on longer text.
            if text.utf16.count > 20_000 { try? await Task.sleep(for: .milliseconds(150)) }
            guard !Task.isCancelled else { return }
            let cancelled = CancelFlag()
            do {
                let result = try await withTaskCancellationHandler {
                    try await withIndicator({ self.isWorking = true }) {
                        try await inBackground { try tester.run(on: text, replacement: replacement, shouldStop: cancelled.get) }
                    }
                } onCancel: { cancelled.set() }
                guard !Task.isCancelled else { return }
                self.result = result
                message = nil
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self.result = nil
                message = error.localizedDescription
            }
            isWorking = false
        }
    }
}

/// Lets a running search see that it is no longer wanted.
final class CancelFlag: Sendable {
    private let lock = NSLock()
    nonisolated(unsafe) private var value = false
    func set() { lock.withLock { value = true } }
    @Sendable func get() -> Bool { lock.withLock { value } }
}

struct RegexView: View {
    @Bindable var model: RegexModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("/").foregroundStyle(.secondary)
                TextField("Pattern", text: $model.pattern, prompt: Text("Regular expression"))
                    .font(.body.monospaced())
                    .textFieldStyle(.roundedBorder)
                    .labelsHidden()
                Text("/").foregroundStyle(.secondary)
                Toggle("i", isOn: model.binding(.caseInsensitive)).help("Ignore case")
                Toggle("m", isOn: model.binding(.multiline)).help("^ and $ match at each line")
                Toggle("s", isOn: model.binding(.dotAll)).help(". matches line breaks too")
                Toggle("x", isOn: model.binding(.extended)).help("Ignore spaces and # comments in the pattern")
            }
            .toggleStyle(.button)
            if let message = model.message { ErrorLabel(message) }
            Pane(summary) {
                HighlightingEditor(text: $model.text, highlights: model.result?.highlights ?? [])
                    .frame(minHeight: 100)
            } actions: {
                if model.isWorking { ProgressView().controlSize(.small) }
                PasteButton { model.text = $0 }
            }
            HStack(alignment: .top, spacing: 12) {
                Pane("Matches") {
                    MatchList(matches: model.result?.matches ?? [])
                }
                VStack(alignment: .leading, spacing: 6) {
                    Toggle("Replace with", isOn: $model.replaces)
                    TextField("Replacement", text: $model.replacement, prompt: Text("$1, $0 or ${name}"))
                        .font(.body.monospaced())
                        .textFieldStyle(.roundedBorder)
                        .disabled(!model.replaces)
                    Pane("Result") {
                        CodeEditor("Replaced text", output: model.result?.replaced ?? "")
                    } actions: {
                        CopyButton(text: model.result?.replaced ?? "")
                    }
                    .opacity(model.replaces ? 1 : 0.4)
                }
            }
        }
        .padding()
        .navigationTitle("Regex Tester")
    }

    private var summary: String {
        guard let result = model.result else { return "Test text" }
        let count = result.matches.count
        if count == 0 { return "Test text · no matches" }
        return "Test text · \(result.truncated ? "first \(count)" : "\(count)") match\(count == 1 ? "" : "es")"
    }
}

private struct MatchList: View {
    let matches: [RegexTester.Match]

    var body: some View {
        if matches.isEmpty {
            ContentUnavailableView("No matches", systemImage: "text.magnifyingglass")
        } else {
            List(matches) { match in
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text("\(match.index + 1)").foregroundStyle(.secondary).monospacedDigit()
                        Text(match.value.isEmpty ? "(empty)" : match.value)
                            .font(.body.monospaced()).lineLimit(2).textSelection(.enabled)
                        Spacer()
                        Text("\(match.range.lowerBound)–\(match.range.upperBound)").font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(match.groups) { group in
                        HStack(spacing: 6) {
                            Text(group.name ?? "$\(group.index)").font(.caption.monospaced()).foregroundStyle(.secondary)
                            Text(group.value ?? "not matched").font(.caption.monospaced())
                                .foregroundStyle(group.value == nil ? .secondary : .primary)
                                .lineLimit(1).textSelection(.enabled)
                        }
                        .padding(.leading, 20)
                    }
                }
            }
            .listStyle(.plain)
        }
    }
}

/// A plain text editor that shades the given ranges.
private struct HighlightingEditor: NSViewRepresentable {
    @Binding var text: String
    let highlights: [NSRange]

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        view.delegate = context.coordinator
        view.isRichText = false
        view.allowsUndo = true
        view.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        view.textContainerInset = NSSize(width: 4, height: 8)
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.setAccessibilityLabel("Test text")
        view.string = text
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let view = scroll.documentView as? NSTextView, let layout = view.layoutManager else { return }
        if view.string != text { view.string = text }
        let length = (view.string as NSString).length
        layout.removeTemporaryAttribute(.backgroundColor, forCharacterRange: NSRange(location: 0, length: length))
        let colors = [NSColor.systemYellow.withAlphaComponent(0.35), NSColor.systemTeal.withAlphaComponent(0.35)]
        for (index, range) in highlights.enumerated() where NSMaxRange(range) <= length {
            layout.addTemporaryAttribute(.backgroundColor, value: colors[index % 2], forCharacterRange: range)
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: HighlightingEditor
        init(_ parent: HighlightingEditor) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            parent.text = view.string
        }
    }
}
