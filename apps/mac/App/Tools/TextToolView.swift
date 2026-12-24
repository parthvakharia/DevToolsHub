import DevTools
import Observation
import SwiftUI

@MainActor
@Observable
final class TextToolModel {
    enum Operation: String, CaseIterable, Identifiable {
        case removeDuplicates = "Remove Duplicates"
        case sort = "Sort"
        case reverse = "Reverse"
        case removeEmpty = "Remove Empty"
        case trim = "Trim"
        case shuffle = "Shuffle"
        case changeCase = "Change Case"
        var id: String { rawValue }
    }

    var input = "" { didSet { if input != oldValue { update(afterTyping: true) } } }
    var operation = Operation.removeDuplicates { didSet { if operation != oldValue { update() } } }
    var split = TextSplit.auto { didSet { if split != oldValue { update() } } }
    var descending = false { didSet { if descending != oldValue { update() } } }
    var sortIgnoresCase = true { didSet { if sortIgnoresCase != oldValue { update() } } }
    var dedupeIgnoresCase = false { didSet { if dedupeIgnoresCase != oldValue { update() } } }
    var textCase = TextCase.camel { didSet { if textCase != oldValue { update() } } }

    private(set) var result: TextResult?
    private(set) var stats = TextStats("")
    private(set) var isWorking = false
    @ObservationIgnored private var work: Task<Void, Never>?

    /// Larger text is worked on away from the main thread, after a pause in typing.
    private static let quickLimit = 100_000

    /// The option that matters for the chosen action, shown beside it.
    var ignoresCase: Bool {
        get { operation == .sort ? sortIgnoresCase : dedupeIgnoresCase }
        set { if operation == .sort { sortIgnoresCase = newValue } else { dedupeIgnoresCase = newValue } }
    }

    private var job: @Sendable (String) -> TextResult {
        let split = split, textCase = textCase
        let action: LineAction? = switch operation {
        case .removeDuplicates: .removeDuplicates
        case .sort: descending ? .sortDescending : .sortAscending
        case .reverse: .reverse
        case .removeEmpty: .removeEmpty
        case .trim: .trim
        case .shuffle: .shuffle
        case .changeCase: nil
        }
        let ignoreCase = operation == .sort ? sortIgnoresCase : dedupeIgnoresCase
        if let action {
            return { action.run($0, split: split, ignoreCase: ignoreCase) }
        }
        return { textCase.run($0, split: split) }
    }

    func update(afterTyping: Bool = false) {
        work?.cancel()
        let text = input, job = job
        guard !text.isEmpty else {
            result = nil
            stats = TextStats("")
            isWorking = false
            return
        }
        guard text.utf8.count > Self.quickLimit else {
            result = job(text)
            stats = TextStats(text)
            isWorking = false
            return
        }
        work = Task {
            if afterTyping { try? await Task.sleep(for: .milliseconds(300)) }
            guard !Task.isCancelled else { return }
            let done = try? await withIndicator({ self.isWorking = true }) {
                try await inBackground { (job(text), TextStats(text)) }
            }
            guard !Task.isCancelled, let done else { return }
            isWorking = false
            result = done.0
            stats = done.1
        }
    }

    /// Shuffles again.
    func rerun() { update() }

    /// Uses the result as the new input, to do another action on it.
    func useResult() {
        guard let result else { return }
        input = result.text
    }
}

struct TextToolView: View {
    @Bindable var model: TextToolModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Buttons when they fit, else a menu.
            ViewThatFits(in: .horizontal) {
                actionPicker.pickerStyle(.segmented).labelsHidden().fixedSize()
                actionPicker.pickerStyle(.menu).fixedSize()
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) {
                    options
                    Spacer(minLength: 0)
                    splitPicker
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 16) { options }
                    splitPicker
                }
            }
            .frame(minHeight: 24)
            HStack(alignment: .top, spacing: 12) {
                Pane("Input") {
                    CodeEditor("Input", text: $model.input)
                } actions: {
                    PasteButton { model.input = $0 }
                }
                Pane("Result") {
                    CodeEditor("Result", output: model.result?.text ?? "")
                        .overlay { if model.isWorking { ProgressView() } }
                } actions: {
                    if model.operation == .shuffle {
                        Button("Shuffle Again", systemImage: "shuffle") { model.rerun() }
                            .labelStyle(.iconOnly)
                            .help("Shuffle again")
                    }
                    Button("Use as Input", systemImage: "arrow.left") { model.useResult() }
                        .help("Replace the input with the result, to do another action on it")
                        .disabled(model.result == nil || model.result?.text == model.input)
                    CopyButton(text: model.result?.text ?? "")
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(statsText)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(model.result?.summary ?? "")
                    .bold()
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.callout)
            .monospacedDigit()
        }
        .padding()
        .navigationTitle("Text")
    }

    private var statsText: String {
        let stats = model.stats
        return [(stats.characters, "character"), (stats.words, "word"), (stats.lines, "line"), (stats.bytes, "byte")]
            .map { "\($0.formatted()) \($1)\($0 == 1 ? "" : "s")" }
            .joined(separator: " · ")
    }

    private var actionPicker: some View {
        Picker("Action", selection: $model.operation) {
            ForEach(TextToolModel.Operation.allCases) { Text($0.rawValue).tag($0) }
        }
    }

    /// Settings for the chosen action.
    @ViewBuilder private var options: some View {
        switch model.operation {
        case .sort:
            Picker("Order", selection: $model.descending) {
                Text("A to Z").tag(false)
                Text("Z to A").tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            Toggle("Ignore case", isOn: $model.ignoresCase).fixedSize()
        case .removeDuplicates:
            Toggle("Ignore case", isOn: $model.ignoresCase)
                .fixedSize()
                .help("Treat Apple and apple as the same. The first one is kept.")
        case .changeCase:
            Picker("To", selection: $model.textCase) {
                ForEach(TextCase.allCases) { Text($0.rawValue).tag($0) }
            }
            .fixedSize()
        default:
            EmptyView()
        }
    }

    private var splitPicker: some View {
        Picker("Split by", selection: $model.split) {
            Text(autoTitle).tag(TextSplit.auto)
            Divider()
            ForEach(TextSplit.allCases.filter { $0 != .auto }) { Text($0.rawValue).tag($0) }
        }
        .fixedSize()
        .help("Auto uses lines when there are several. One line is split by commas, semicolons, tabs or |, or else by spaces.")
    }

    private var autoTitle: String {
        guard model.split == .auto, let used = model.result?.splitBy else { return "Auto" }
        return "Auto (\(used.rawValue.lowercased()))"
    }
}
