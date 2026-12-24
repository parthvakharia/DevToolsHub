import DevTools
import Observation
import SwiftUI

@MainActor
@Observable
final class PasswordModel {
    var options = PasswordGenerator() { didSet { if options != oldValue { generate() } } }
    private(set) var password = ""

    init() { generate() }

    func generate() { password = options.generate() ?? "" }
}

struct PasswordView: View {
    @Bindable var model: PasswordModel

    var body: some View {
        Form {
            Section {
                if model.password.isEmpty {
                    ErrorLabel("Turn on at least one kind of character.")
                } else {
                    SecretText(
                        label: "Password", text: model.password,
                        font: .monospacedSystemFont(ofSize: NSFont.preferredFont(forTextStyle: .title3).pointSize, weight: .regular),
                        fitsText: true)
                        .padding(.vertical, 6)
                    LabeledContent("Strength") {
                        Text("\(model.options.strength.rawValue), about \(Int(model.options.entropy)) bits")
                            .foregroundStyle(color)
                    }
                }
                HStack {
                    Spacer()
                    Button("Generate", systemImage: "arrow.clockwise") { model.generate() }
                        .keyboardShortcut(.return)
                    CopyButton(text: model.password, isSecret: true)
                }
            }
            Section("Options") {
                LabeledContent("Length") {
                    HStack {
                        Slider(value: Binding(
                            get: { Double(model.options.length) },
                            set: { model.options.length = Int($0.rounded()) }
                        ), in: Double(PasswordGenerator.lengthRange.lowerBound)...Double(PasswordGenerator.lengthRange.upperBound))
                        .accessibilityLabel("Length")
                        Text("\(model.options.length)").monospacedDigit().frame(width: 32, alignment: .trailing)
                        Stepper("Length", value: $model.options.length, in: PasswordGenerator.lengthRange)
                            .labelsHidden()
                    }
                }
                Toggle("Lowercase letters", isOn: $model.options.lowercase)
                Toggle("Uppercase letters", isOn: $model.options.uppercase)
                Toggle("Numbers", isOn: $model.options.digits)
                Toggle("Symbols", isOn: $model.options.symbols)
                Toggle("Avoid lookalikes, such as O and 0", isOn: $model.options.avoidsLookalikes)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Password")
    }

    private var color: Color {
        switch model.options.strength {
        case .weak: .red
        case .fair: .orange
        case .strong, .veryStrong: .green
        }
    }
}
