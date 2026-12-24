import AppKit
import DevTools
import Observation
import SwiftUI
import UniformTypeIdentifiers

@MainActor
@Observable
final class QRModel {
    var text = "" { didSet { if text != oldValue { update() } } }
    var correction = QRCodeMaker.Correction.medium { didSet { if correction != oldValue { update() } } }
    /// Swaps localhost for this Mac's network address, so a phone on the same Wi-Fi can open it.
    var usesNetworkAddress = true { didSet { if usesNetworkAddress != oldValue { update() } } }
    private(set) var image: NSImage?
    private(set) var cgImage: CGImage?
    private(set) var encoded = ""
    private(set) var networkAddress: String?
    private(set) var message: String?

    init() {
        networkAddress = QRCodeMaker.localNetworkAddress()
        text = "http://localhost:3000"
        update()
    }

    var pointsToLocalhost: Bool { QRCodeMaker.pointsToLocalhost(text) }

    func refreshAddress() {
        networkAddress = QRCodeMaker.localNetworkAddress()
        update()
    }

    func update() {
        message = nil
        var content = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if usesNetworkAddress, pointsToLocalhost, let networkAddress {
            content = QRCodeMaker.replacingLocalhost(in: content, with: networkAddress)
        }
        encoded = content
        guard !content.isEmpty else {
            cgImage = nil
            image = nil
            return
        }
        guard content.utf8.count <= QRCodeMaker.byteLimit, let made = QRCodeMaker.image(for: content, correction: correction) else {
            cgImage = nil
            image = nil
            message = "This is too long for a QR code. The most is about \(QRCodeMaker.byteLimit) bytes, less with more error correction."
            return
        }
        cgImage = made
        image = NSImage(cgImage: made, size: NSSize(width: made.width, height: made.height))
    }

    func copyImage() {
        guard let image else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects([image])
    }

    func save() {
        guard let cgImage, let png = NSBitmapImageRep(cgImage: cgImage).representation(using: .png, properties: [:]) else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "QR Code.png"
        panel.allowedContentTypes = [.png]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try png.write(to: url, options: .atomic) } catch { message = error.localizedDescription }
    }
}

struct QRView: View {
    @Bindable var model: QRModel

    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            Form {
                Section {
                    TextField("Text or URL", text: $model.text, prompt: Text("http://localhost:3000"), axis: .vertical)
                        .font(.body.monospaced())
                        .lineLimit(3...10)
                    if model.pointsToLocalhost {
                        if let address = model.networkAddress {
                            Toggle("Use this Mac’s network address (\(address))", isOn: $model.usesNetworkAddress)
                            Text("Your phone can’t open localhost. With this on, it opens your Mac at \(address), if it’s on the same Wi-Fi and the server listens on all addresses (such as 0.0.0.0), not only 127.0.0.1.")
                                .font(.caption).foregroundStyle(.secondary)
                        } else {
                            Label("This Mac isn’t on a network, so a phone can’t reach localhost.", systemImage: "wifi.slash")
                                .foregroundStyle(.secondary)
                            Button("Check Again") { model.refreshAddress() }
                        }
                    }
                    Picker("Error correction", selection: $model.correction) {
                        ForEach(QRCodeMaker.Correction.allCases) { Text($0.title).tag($0) }
                    }
                    .help("More correction still scans when part of the code is covered or damaged, but makes it denser.")
                    if let message = model.message { ErrorLabel(message) }
                }
                if model.image != nil, model.encoded != model.text.trimmingCharacters(in: .whitespacesAndNewlines) {
                    Section("Encoded") {
                        Text(model.encoded).font(.callout.monospaced()).textSelection(.enabled)
                    }
                }
            }
            .formStyle(.grouped)
            VStack(spacing: 12) {
                Group {
                    if let image = model.image {
                        Image(nsImage: image)
                            .interpolation(.none) // Keeps the squares sharp.
                            .resizable()
                            .scaledToFit()
                            .padding(16)
                            .background(.white, in: .rect(cornerRadius: 12))
                            .accessibilityLabel("QR code for \(model.encoded)")
                    } else {
                        ContentUnavailableView("Type something to make a QR code", systemImage: "qrcode")
                    }
                }
                .frame(width: 280, height: 280)
                HStack {
                    Button("Copy Image", systemImage: "doc.on.doc") { model.copyImage() }
                    Button("Save…") { model.save() }
                }
                .disabled(model.image == nil)
            }
            .padding(.top)
            .padding(.trailing)
        }
        .navigationTitle("QR Code")
    }
}
