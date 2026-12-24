import AppKit
import DevTools
import Observation
import SwiftUI

@MainActor
@Observable
final class ColorModel {
    var input = "#4F46E5" {
        didSet {
            guard input != oldValue else { return }
            let parsed = ColorValue.parse(input)
            isValid = parsed != nil
            // Keeps showing the last good color while you type.
            if let parsed { color = parsed }
        }
    }
    private(set) var color = ColorValue.parse("#4F46E5")!
    private(set) var isValid = true
    var background = "#FFFFFF"

    var backgroundColor: ColorValue? { ColorValue.parse(background) }

    func set(_ value: ColorValue) {
        color = value
        input = value.hex
        isValid = true
    }

    /// The macOS magnifier: click anywhere on screen to take that color. Needs no permission.
    func pickFromScreen() {
        NSColorSampler().show { [weak self] picked in
            guard let picked, let srgb = picked.usingColorSpace(.sRGB) else { return }
            Task { @MainActor in
                self?.set(ColorValue(red: srgb.redComponent, green: srgb.greenComponent, blue: srgb.blueComponent, alpha: srgb.alphaComponent))
            }
        }
    }

    func swapForContrast() {
        let foreground = color.hex
        if let backgroundColor { set(backgroundColor) }
        background = foreground
    }
}

extension ColorValue {
    var swiftUIColor: Color { Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha) }

    init(_ color: Color) {
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? .black
        self.init(red: ns.redComponent, green: ns.greenComponent, blue: ns.blueComponent, alpha: ns.alphaComponent)
    }
}

struct ColorView: View {
    @Bindable var model: ColorModel

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(model.color.swiftUIColor)
                        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.separator) }
                        .frame(width: 64, height: 64)
                        .accessibilityLabel("Color sample")
                    VStack(alignment: .leading, spacing: 6) {
                        TextField("Color", text: $model.input, prompt: Text("#FF8800, rgb(255 136 0) or hsl(32 100% 50%)"))
                            .font(.title3.monospaced())
                            .textFieldStyle(.roundedBorder)
                            .labelsHidden()
                        HStack {
                            Button("Pick from Screen", systemImage: "eyedropper") { model.pickFromScreen() }
                            ColorPicker("Color Panel", selection: Binding(
                                get: { model.color.swiftUIColor }, set: { model.set(ColorValue($0)) }))
                            PasteButton { model.input = $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                        }
                    }
                }
                if !model.isValid, !model.input.isEmpty {
                    ErrorLabel("Use HEX (#RGB or #RRGGBB), rgb() or hsl().")
                }
            }
            Section("Formats") {
                row("HEX", model.color.hex)
                row("RGB", model.color.rgb)
                row("HSL", model.color.hslString)
                row("SwiftUI", model.color.swiftUI)
            }
            ContrastSection(model: model)
        }
        .formStyle(.grouped)
        .navigationTitle("Color")
    }

    private func row(_ title: String, _ value: String) -> some View {
        LabeledContent(title) {
            HStack {
                Text(value).font(.body.monospaced()).textSelection(.enabled)
                CopyButton(text: value).labelStyle(.iconOnly).buttonStyle(.borderless)
            }
        }
    }
}

private struct ContrastSection: View {
    @Bindable var model: ColorModel

    var body: some View {
        Section("Contrast") {
            HStack {
                TextField("Background", text: $model.background, prompt: Text("#FFFFFF"))
                    .font(.body.monospaced())
                Button("Swap", systemImage: "arrow.left.arrow.right") { model.swapForContrast() }
                    .disabled(model.backgroundColor == nil)
                    .help("Swap the text and background colors")
            }
            if let background = model.backgroundColor {
                let grade = ColorValue.grade(model.color, on: background)
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Sample text").font(.title2.bold())
                        Text("Body text at normal size").font(.body)
                    }
                    .foregroundStyle(model.color.swiftUIColor)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(background.swiftUIColor, in: .rect(cornerRadius: 8))
                    .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.separator) }
                    VStack(alignment: .trailing, spacing: 4) {
                        Text(String(format: "%.2f : 1", grade.ratio)).font(.title2.monospacedDigit().bold())
                        Text("contrast ratio").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 6) {
                    GridRow {
                        Text("")
                        Text("AA").font(.caption.bold())
                        Text("AAA").font(.caption.bold())
                    }
                    GridRow {
                        Text("Normal text")
                        badge(grade.normalAA)
                        badge(grade.normalAAA)
                    }
                    GridRow {
                        Text("Large text (18 pt, or 14 pt bold)")
                        badge(grade.largeAA)
                        badge(grade.largeAAA)
                    }
                }
            } else {
                ErrorLabel("Enter a background color to check contrast.")
            }
        }
    }

    private func badge(_ passes: Bool) -> some View {
        Label(passes ? "Pass" : "Fail", systemImage: passes ? "checkmark.circle.fill" : "xmark.circle.fill")
            .foregroundStyle(passes ? .green : .red)
    }
}
