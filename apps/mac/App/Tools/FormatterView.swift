import AppKit
import DevTools
import Observation
import SwiftUI

@MainActor
@Observable
final class FormatterModel {
    var language = FormatLanguage.json {
        didSet {
            guard language != oldValue else { return }
            if !language.actions.contains(action) { action = .format }
            update()
        }
    }
    var action = FormatAction.format { didSet { if action != oldValue { update() } } }
    var indent = FormatIndent.two { didSet { if indent != oldValue { update() } } }
    var input = "" {
        didSet {
            guard input != oldValue else { return }
            if input.isEmpty { find.startOver() }
            find.input.setText(input)
            // Only for pasted or opened text, so the language doesn't change while typing.
            if FormatLanguage.isPaste(input, over: oldValue), let detected = FormatLanguage.detect(input), detected != language {
                language = detected // Also updates the result.
            } else {
                update(afterTyping: true)
            }
        }
    }
    let find = FindState()

    enum ResultView: String, CaseIterable { case text = "Text", tree = "Tree" }
    var resultView = ResultView(rawValue: UserDefaults.standard.string(forKey: "formatter.view") ?? "") ?? .text {
        didSet {
            guard resultView != oldValue else { return }
            UserDefaults.standard.set(resultView.rawValue, forKey: "formatter.view")
            update()
        }
    }
    /// Whether the result is JSON.
    var canShowTree: Bool { language == .json || action == .convertToJSON }
    var showsTree: Bool { canShowTree && resultView == .tree }
    var fileName: String { "result." + (canShowTree ? "json" : language.rawValue) }

    private(set) var output = "" { didSet { if output != oldValue { find.result.setText(output) } } }
    private(set) var tree: JSONTreeState? {
        didSet { if tree !== oldValue { find.result.setText(tree?.tree.source.text ?? output) } }
    }
    private(set) var message: String?
    /// On only when the work takes long enough to notice.
    private(set) var isWorking = false
    @ObservationIgnored private var work: Task<Void, Never>?

    func cancel() {
        work?.cancel()
        isWorking = false
        output = ""
        tree = nil
        message = "Canceled. Change the input or an option to try again."
    }

    private enum Output: Sendable { case text(String), tree(JSONTree) }

    private func update(afterTyping: Bool = false) {
        work?.cancel()
        isWorking = false
        guard !input.allSatisfy(\.isWhitespace) else {
            output = ""
            tree = nil
            message = nil
            return
        }
        work = Task { [action, language, input, indent, showsTree] in
            if afterTyping { try? await Task.sleep(for: .milliseconds(250)) }
            guard !Task.isCancelled else { return }
            let result: Result<Output, any Error>
            do {
                result = .success(try await withIndicator({
                    self.isWorking = true
                    // Free the old result's memory before making a large new one.
                    self.output = ""
                    self.tree = nil
                }) {
                    // The tree reads JSON input directly, so there's no need to format it first.
                    let text = showsTree && language == .json
                        ? input : try await TextFormatter.run(action, language, input, indent: indent)
                    return showsTree ? .tree(try await inBackground { try JSONTree(text) }) : .text(text)
                })
            } catch { result = .failure(error) }
            guard !Task.isCancelled else { return } // Something newer replaced this.
            isWorking = false
            output = ""
            tree = nil
            message = nil
            switch result {
            case .success(.text(let text)): output = text
            case .success(.tree(let new)): tree = JSONTreeState(new)
            case .failure(let error): message = error.localizedDescription
            }
        }
    }
}

struct FormatterView: View {
    @Bindable var model: FormatterModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 16) {
                Picker("Language", selection: $model.language) {
                    ForEach(FormatLanguage.allCases, id: \.self) { Text($0.title) }
                }
                .fixedSize()
                Picker("Action", selection: $model.action) {
                    ForEach(model.language.actions, id: \.self) { Text($0.rawValue) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .disabled(model.showsTree && model.language == .json)
                if !model.showsTree, model.action != .minify {
                    Picker("Indent", selection: $model.indent) {
                        ForEach(FormatIndent.allCases, id: \.self) { Text($0.rawValue) }
                    }
                    .fixedSize()
                }
                Spacer()
                Button("Find", systemImage: "magnifyingglass") { model.find.show() }
                    .keyboardShortcut("f")
                    .help("Find in input and result (⌘F)")
            }
            if model.find.isShown { FindBar(find: model.find) }
            HSplitView {
                Pane("Input") {
                    CodeEditor("Input", text: $model.input, find: model.find.input.highlight)
                } actions: {
                    OpenFileButton { model.input = $0 }
                    PasteButton { model.input = $0 }
                }
                .frame(minWidth: 180)
                .padding(.trailing, 6)
                Pane("Result") {
                    Group {
                        if model.showsTree, let tree = model.tree {
                            JSONTreeView(state: tree, find: model.find.result.highlight)
                        } else {
                            CodeEditor("Result", output: model.output, find: model.find.result.highlight)
                        }
                    }
                    .overlay { if model.isWorking { WorkingOverlay(cancel: model.cancel) } }
                } actions: {
                    if model.canShowTree {
                        Picker("View", selection: $model.resultView) {
                            ForEach(FormatterModel.ResultView.allCases, id: \.self) { Text($0.rawValue) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                    }
                    if !model.showsTree {
                        SaveButton(text: model.output, fileName: model.fileName)
                        CopyButton(text: model.output)
                    }
                }
                .frame(minWidth: 180)
                .padding(.leading, 6)
            }
            if let message = model.message { ErrorLabel(message) }
        }
        .padding()
        .navigationTitle("Formatter")
    }
}
