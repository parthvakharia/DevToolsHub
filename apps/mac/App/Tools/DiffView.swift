import DevTools
import Observation
import SwiftUI

@MainActor
@Observable
final class DiffModel {
    enum Layout: String, CaseIterable { case sideBySide = "Side by side", inline = "Inline" }
    /// The position is the identity, so scrolling stays put while typing.
    struct Entry: Identifiable, Sendable { let id: Int; let item: DiffItem }

    var left = "" { didSet { if left != oldValue { compare(afterTyping: true) } } }
    var right = "" { didSet { if right != oldValue { compare(afterTyping: true) } } }
    var options = DiffOptions() { didSet { if options != oldValue { compare() } } }
    var layout = Layout.sideBySide { didSet { if layout != oldValue { compare() } } }
    var onlyChanges = false { didSet { if onlyChanges != oldValue { compare() } } }
    private(set) var diff: TextDiff?
    private(set) var entries: [Entry] = []
    private(set) var message: String?
    /// On only when the work takes long enough to notice.
    private(set) var isWorking = false
    @ObservationIgnored private var work: Task<Void, Never>?

    func swap() { (left, right) = (right, left) }

    func cancel() {
        work?.cancel()
        show(nil, message: "Canceled. Change the text or an option to try again.")
    }

    private func show(_ new: TextDiff?, _ newEntries: [Entry] = [], message newMessage: String? = nil) {
        isWorking = false
        diff = new
        entries = newEntries
        message = newMessage
    }

    private func compare(afterTyping: Bool = false) {
        work?.cancel()
        isWorking = false
        guard !left.isEmpty || !right.isEmpty else { return show(nil) }
        guard max(left.utf8.count, right.utf8.count) <= TextDiff.sizeLimit else {
            let limit = TextDiff.sizeLimit.formatted(.byteCount(style: .file))
            return show(nil, message: "This is too large to compare. The limit is \(limit) on each side.")
        }
        work = Task { [left, right, options, layout, onlyChanges] in
            if afterTyping { try? await Task.sleep(for: .milliseconds(250)) }
            guard !Task.isCancelled else { return }
            let result = try? await withIndicator({ self.isWorking = true }) {
                try await inBackground {
                    let diff = TextDiff(left, right, options: options)
                    try Task.checkCancellation()
                    let items = diff.items(context: onlyChanges ? 3 : nil, inline: layout == .inline)
                    return (diff, items.enumerated().map { Entry(id: $0.offset, item: $0.element) })
                }
            }
            guard !Task.isCancelled, let (diff, entries) = result else { return }
            show(diff, entries)
        }
    }
}

struct DiffView: View {
    @Bindable var model: DiffModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 16) {
                Picker("Layout", selection: $model.layout) {
                    ForEach(DiffModel.Layout.allCases, id: \.self) { Text($0.rawValue) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Toggle("Only changes", isOn: $model.onlyChanges)
                Menu("Ignore") {
                    Toggle("Spaces", isOn: $model.options.ignoresWhitespace)
                    Toggle("Upper and lower case", isOn: $model.options.ignoresCase)
                }
                .fixedSize()
                Spacer()
                Button("Swap", systemImage: "arrow.left.arrow.right") { model.swap() }
            }
            VSplitView {
                HStack(spacing: 12) {
                    Pane("Original") {
                        CodeEditor("Original", text: $model.left)
                    } actions: {
                        OpenFileButton { model.left = $0 }
                        PasteButton { model.left = $0 }
                    }
                    Pane("Changed") {
                        CodeEditor("Changed", text: $model.right)
                    } actions: {
                        OpenFileButton { model.right = $0 }
                        PasteButton { model.right = $0 }
                    }
                }
                .frame(minHeight: 110)
                .padding(.bottom, 6)
                Pane("Differences") {
                    result.frame(maxWidth: .infinity, maxHeight: .infinity)
                        .overlay { if model.isWorking { WorkingOverlay(cancel: model.cancel) } }
                } actions: {
                    if let diff = model.diff, !diff.isIdentical {
                        Text("\(diff.removed) removed").foregroundStyle(.red)
                        Text("\(diff.added) added").foregroundStyle(.green)
                    }
                }
                .frame(minHeight: 140)
                .padding(.top, 6)
            }
        }
        .padding()
        .navigationTitle("Diff")
    }

    @ViewBuilder private var result: some View {
        if let message = model.message {
            ErrorLabel(message).padding()
        } else if let diff = model.diff {
            if diff.isIdentical {
                ContentUnavailableView("No differences", systemImage: "equal.circle")
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(model.entries) { DiffItemView(item: $0.item, isInline: model.layout == .inline) }
                    }
                }
            }
        } else {
            Text("Add text on both sides to compare.").foregroundStyle(.secondary)
        }
    }
}

private struct DiffItemView: View {
    let item: DiffItem
    let isInline: Bool

    var body: some View {
        switch item {
        case .skipped(let count):
            Text("\(count) unchanged lines")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
                .background(.quaternary.opacity(0.5))
        case .row(let row) where isInline:
            let isRemoved = row.right == nil
            DiffLineView(
                line: row.left ?? row.right,
                numbers: [row.left?.number, row.right?.number],
                change: row.isSame ? .same : isRemoved ? .removed : .added)
        case .row(let row):
            HStack(spacing: 0) {
                DiffLineView(line: row.left, numbers: [row.left?.number], change: row.isSame ? .same : .removed)
                Divider()
                DiffLineView(line: row.right, numbers: [row.right?.number], change: row.isSame ? .same : .added)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct DiffLineView: View {
    enum Change { case same, removed, added }

    let line: DiffLine?
    let numbers: [Int?]
    let change: Change

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            ForEach(numbers.indices, id: \.self) { index in
                Text(numbers[index].map(String.init) ?? "")
                    .foregroundStyle(.secondary)
                    .frame(width: 36, alignment: .trailing)
            }
            // The sign means color isn't the only clue.
            Text(line == nil || change == .same ? " " : change == .removed ? "−" : "+")
                .foregroundStyle(color)
                .accessibilityLabel(change == .removed ? "Removed" : change == .added ? "Added" : "")
            Text(content)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(.body, design: .monospaced))
        .padding(.horizontal, 6)
        .padding(.vertical, 1)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(line == nil ? AnyShapeStyle(.quaternary.opacity(0.4)) : AnyShapeStyle(color.opacity(0.12)))
    }

    private var color: Color {
        switch change {
        case .same: .clear
        case .removed: .red
        case .added: .green
        }
    }

    private var content: AttributedString {
        var text = AttributedString()
        var room = 5000 // A line of many thousands of characters would freeze the app.
        for span in line?.spans ?? [] {
            guard room > 0 else { break }
            var part = AttributedString(String(span.text.prefix(room)))
            room -= span.text.utf8.count
            if span.isChanged { part.backgroundColor = color.opacity(0.35) }
            text += part
        }
        if room < 0 { text += AttributedString("… (long line, rest not shown)") }
        return text
    }
}
