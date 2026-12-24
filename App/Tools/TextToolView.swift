import DevTools
import Observation
import SwiftUI

@MainActor
@Observable
final class TextToolModel {
    var input = "" {
        didSet {
            guard input != oldValue else { return }
            updateStats()
            if !isApplying { previous = nil }
        }
    }
    private(set) var stats: TextStats? = TextStats("")
    /// The text before the last change made here, for Undo.
    private(set) var previous: String?
    @ObservationIgnored private var isApplying = false

    /// Above this, counting waits for a pause in typing and runs away from the main thread.
    private static let liveStatsLimit = 100_000
    @ObservationIgnored private var counting: Task<Void, Never>?

    private func updateStats() {
        counting?.cancel()
        guard input.utf8.count > Self.liveStatsLimit else {
            stats = TextStats(input)
            return
        }
        let text = input
        counting = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let counted = try? await inBackground({ TextStats(text) }), !Task.isCancelled else { return }
            stats = counted
        }
    }

    private(set) var isWorking = false
    @ObservationIgnored private var work: Task<Void, Never>?

    /// Works away from the main thread, since sorting or converting a few MB takes a moment.
    func apply(_ change: @escaping @Sendable (String) -> String) {
        let before = input
        work?.cancel()
        work = Task {
            let after = try? await withIndicator({ self.isWorking = true }) { try await inBackground { change(before) } }
            guard !Task.isCancelled else { return }
            isWorking = false
            // Skip it if the text was edited meanwhile.
            guard let after, input == before, after != before else { return }
            isApplying = true
            input = after
            isApplying = false
            previous = before
        }
    }

    func undo() {
        guard let previous else { return }
        isApplying = true
        input = previous
        isApplying = false
        self.previous = nil
    }
}

struct TextToolView: View {
    @Bindable var model: TextToolModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Menu("Change Case") {
                    ForEach(TextCase.allCases) { textCase in
                        Button(textCase.rawValue) { model.apply(textCase.apply) }
                    }
                }
                .fixedSize()
                Menu("Lines") {
                    ForEach(LineAction.allCases) { action in
                        Button(action.rawValue) { model.apply(action.apply) }
                    }
                }
                .fixedSize()
                Spacer()
                if model.previous != nil {
                    Button("Undo", systemImage: "arrow.uturn.backward") { model.undo() }
                }
            }
            .disabled(model.input.isEmpty || model.isWorking)
            Pane("Text") {
                CodeEditor("Text", text: $model.input)
                    .overlay { if model.isWorking { ProgressView() } }
            } actions: {
                PasteButton { model.input = $0 }
                CopyButton(text: model.input)
            }
            HStack(spacing: 18) {
                if let stats = model.stats {
                    stat("Characters", stats.characters)
                    stat("Words", stats.words)
                    stat("Lines", stats.lines)
                    stat("Bytes (UTF-8)", stats.bytes)
                }
            }
            .font(.callout)
        }
        .padding()
        .navigationTitle("Text")
    }

    private func stat(_ title: String, _ value: Int) -> some View {
        HStack(spacing: 4) {
            Text(value.formatted()).monospacedDigit().bold()
            Text(title).foregroundStyle(.secondary)
        }
    }
}
