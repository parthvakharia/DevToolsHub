import DevTools
import Observation
import SwiftUI

@MainActor
@Observable
final class UUIDModel {
    var options = UUIDGenerator() { didSet { if options != oldValue { generate() } } }
    private(set) var output = ""

    init() { generate() }

    func generate() { output = options.generate().joined(separator: "\n") }
}

struct UUIDView: View {
    @Bindable var model: UUIDModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 16) {
                Picker("Version", selection: $model.options.version) {
                    ForEach(UUIDGenerator.Version.allCases, id: \.self) { Text($0.rawValue) }
                }
                .fixedSize()
                TextField("How many", value: Binding(
                    get: { model.options.count },
                    set: { model.options.count = min(max($0, UUIDGenerator.countRange.lowerBound),
                                                     UUIDGenerator.countRange.upperBound) }
                ), format: .number)
                .frame(width: 60)
                .help("1 to 1,000")
                Stepper("How many", value: $model.options.count, in: UUIDGenerator.countRange).labelsHidden()
                Toggle("Uppercase", isOn: $model.options.uppercase)
                Toggle("Hyphens", isOn: $model.options.hyphens)
            }
            Pane("UUIDs") {
                CodeEditor("Generated UUIDs", output: model.output)
            } actions: {
                Button("Generate", systemImage: "arrow.clockwise") { model.generate() }
                    .keyboardShortcut(.return)
                CopyButton(text: model.output)
            }
        }
        .padding()
        .navigationTitle("UUID")
    }
}
