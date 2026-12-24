import DevTools
import Observation
import SwiftUI

@MainActor
@Observable
final class URLModel {
    enum Direction: String, CaseIterable { case encode = "Encode", decode = "Decode" }

    var input = "" { didSet { if input != oldValue { update() } } }
    var direction = Direction.decode { didSet { if direction != oldValue { update() } } }
    var mode = URLCoder.Mode.component { didSet { if mode != oldValue { update() } } }
    private(set) var output = ""
    private(set) var message: String?
    private(set) var breakdown: URLCoder.Breakdown?

    /// Above this, the breakdown is skipped so typing stays quick.
    private static let breakdownLimit = 64 * 1024

    func update() {
        message = nil
        if input.isEmpty {
            output = ""
        } else if direction == .encode {
            output = URLCoder.encode(input, mode: mode)
        } else {
            do { output = try URLCoder.decode(input, mode: mode) } catch {
                output = ""
                message = error.localizedDescription
            }
        }
        // The input if it is a URL, since decoding first can turn an encoded & into a real one.
        // Otherwise the decoded result, such as a URL that was encoded as one value.
        guard input.utf8.count <= Self.breakdownLimit else { return breakdown = nil }
        breakdown = URLCoder.breakdown(input) ?? (direction == .decode ? URLCoder.breakdown(output) : nil)
    }

    func swap() {
        let result = output
        direction = direction == .encode ? .decode : .encode
        input = result
    }
}

struct URLView: View {
    @Bindable var model: URLModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 16) {
                Picker("Direction", selection: $model.direction) {
                    ForEach(URLModel.Direction.allCases, id: \.self) { Text($0.rawValue) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                Picker("For", selection: $model.mode) {
                    ForEach(URLCoder.Mode.allCases, id: \.self) { Text($0.rawValue) }
                }
                .fixedSize()
                .help("Component: one value, so / ? & = are encoded too. Whole URL: keeps the URL working. Form: spaces become +.")
                Spacer()
                Button("Swap", systemImage: "arrow.up.arrow.down") { model.swap() }
                    .disabled(model.output.isEmpty)
                    .help("Use the result as the input")
            }
            Pane("Input") {
                CodeEditor("Input", text: $model.input).frame(minHeight: 70)
            } actions: {
                PasteButton { model.input = $0 }
            }
            if let message = model.message { ErrorLabel(message) }
            Pane("Result") {
                CodeEditor("Result", output: model.output).frame(minHeight: 70)
            } actions: {
                CopyButton(text: model.output)
            }
            if let breakdown = model.breakdown {
                URLBreakdownView(breakdown: breakdown)
            }
        }
        .padding()
        .navigationTitle("URL")
    }
}

private struct URLBreakdownView: View {
    let breakdown: URLCoder.Breakdown

    var body: some View {
        Pane("Parts") {
            ScrollView {
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 6) {
                    ForEach(breakdown.parts) { part in
                        GridRow {
                            Text(part.name).foregroundStyle(.secondary)
                            Text(part.value).font(.body.monospaced()).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    if !breakdown.query.isEmpty {
                        Divider().gridCellColumns(2)
                        GridRow {
                            Text("Query").font(.headline)
                            Text("\(breakdown.query.count) parameter\(breakdown.query.count == 1 ? "" : "s")").foregroundStyle(.secondary)
                        }
                        ForEach(breakdown.query) { item in
                            GridRow {
                                Text(item.name).font(.body.monospaced()).textSelection(.enabled)
                                Text(item.value ?? "(no value)").font(.body.monospaced())
                                    .foregroundStyle(item.value == nil ? .secondary : .primary)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                }
                .padding(10)
            }
            .frame(minHeight: 80, maxHeight: 260)
        }
    }
}
