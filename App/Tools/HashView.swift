import AppKit
import DevTools
import Observation
import SwiftUI
import UniformTypeIdentifiers

@MainActor
@Observable
final class HashModel {
    enum Source: String, CaseIterable { case text = "Text", file = "File" }

    var source = Source.text { didSet { if source != oldValue { update() } } }
    var input = "" { didSet { if input != oldValue { update() } } }
    var usesHMAC = false { didSet { if usesHMAC != oldValue { update() } } }
    var key = "" { didSet { if key != oldValue { update() } } }
    var uppercase = false
    /// A checksum to compare with, such as from a .sha256 file.
    var expected = ""
    private(set) var file: URL?
    private(set) var results: [HashAlgorithm: Data] = [:]
    private(set) var message: String?
    private(set) var isWorking = false
    @ObservationIgnored private var work: Task<Void, Never>?

    var expectedChecksum: String? { HashCalculator.expectedChecksum(in: expected) }
    var matchedAlgorithm: HashAlgorithm? { expectedChecksum.flatMap { HashCalculator.match($0, in: results) } }

    func text(for algorithm: HashAlgorithm) -> String {
        results[algorithm].map { HashCalculator.hex($0, uppercase: uppercase) } ?? ""
    }

    func update() {
        work?.cancel()
        isWorking = false
        message = nil
        switch source {
        case .text:
            let data = Data(input.utf8), key = Data(key.utf8), hmac = usesHMAC
            // Short text is instant. Long text is hashed away from the main thread.
            guard data.count > 1_000_000 else {
                results = Self.hash(data, key: hmac ? key : nil)
                return
            }
            work = Task {
                let result = try? await withIndicator({ self.isWorking = true }) {
                    try await inBackground { Self.hash(data, key: hmac ? key : nil) }
                }
                guard !Task.isCancelled, let result else { return }
                isWorking = false
                results = result
            }
        case .file:
            results = [:]
            guard let file else { return }
            work = Task {
                do {
                    let result = try await withIndicator({ self.isWorking = true }) {
                        try await inBackground { try HashCalculator.digests(ofFile: file, HashAlgorithm.allCases) }
                    }
                    guard !Task.isCancelled else { return }
                    results = result
                } catch is CancellationError {
                    return
                } catch {
                    guard !Task.isCancelled else { return }
                    message = error.localizedDescription
                }
                isWorking = false
            }
        }
    }

    private nonisolated static func hash(_ data: Data, key: Data?) -> [HashAlgorithm: Data] {
        Dictionary(uniqueKeysWithValues: HashAlgorithm.allCases.map { algorithm in
            (algorithm, key.map { HashCalculator.hmac(data, key: $0, algorithm) } ?? HashCalculator.digest(data, algorithm))
        })
    }

    func cancel() {
        work?.cancel()
        isWorking = false
    }

    func chooseFile() {
        let panel = NSOpenPanel()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        open(url)
    }

    func open(_ url: URL) {
        source = .file
        file = url
        // A checksum file next to it, such as ubuntu.iso.sha256, is filled in for you.
        if expected.isEmpty {
            for suffix in ["sha256", "sha512", "sha1", "md5", "sha256sum"] {
                let sidecar = url.appendingPathExtension(suffix)
                if let text = try? String(contentsOf: sidecar, encoding: .utf8), text.utf8.count < 10_000,
                   HashCalculator.expectedChecksum(in: text) != nil {
                    expected = text
                    break
                }
            }
        }
        update()
    }

    func openChecksumFile() {
        let panel = NSOpenPanel()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let text = try? String(contentsOf: url, encoding: .utf8), text.utf8.count < 1_000_000 else {
            message = "That file isn’t a checksum file."
            return
        }
        // A list of checksums for many files: take the line that names this one.
        if let name = file?.lastPathComponent, let line = HashCalculator.checksumLine(for: name, in: text) {
            expected = line
        } else {
            expected = text
        }
        if HashCalculator.expectedChecksum(in: expected) == nil { message = "No checksum found in that file." }
    }
}

struct HashView: View {
    @Bindable var model: HashModel
    @State private var isDropTarget = false

    var body: some View {
        Form {
            Section {
                Picker("Hash", selection: $model.source) {
                    ForEach(HashModel.Source.allCases, id: \.self) { Text($0.rawValue) }
                }
                .pickerStyle(.segmented)
                if model.source == .text {
                    TextField("Text", text: $model.input, prompt: Text("Text to hash"), axis: .vertical)
                        .font(.body.monospaced())
                        .lineLimit(3...8)
                    Toggle("HMAC with a secret key", isOn: $model.usesHMAC)
                    if model.usesHMAC {
                        SecureField("Key", text: $model.key)
                    }
                } else {
                    HStack {
                        if let file = model.file {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: file.path)).resizable().frame(width: 24, height: 24)
                            Text(file.lastPathComponent).lineLimit(1).truncationMode(.middle)
                        } else {
                            Text("Drop a file here, or choose one.").foregroundStyle(.secondary)
                        }
                        Spacer()
                        if model.isWorking { ProgressView().controlSize(.small); Button("Cancel") { model.cancel() } }
                        Button("Choose File…") { model.chooseFile() }
                    }
                    .padding(6)
                    .background(isDropTarget ? Color.accentColor.opacity(0.15) : .clear, in: .rect(cornerRadius: 6))
                }
                if let message = model.message { ErrorLabel(message) }
            }
            Section {
                ForEach(HashAlgorithm.allCases) { algorithm in
                    LabeledContent {
                        HStack {
                            Text(model.text(for: algorithm))
                                .font(.callout.monospaced())
                                .textSelection(.enabled)
                                .lineLimit(2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if model.matchedAlgorithm == algorithm {
                                Image(systemName: "checkmark.seal.fill").foregroundStyle(.green).accessibilityLabel("Matches")
                            }
                            CopyButton(text: model.text(for: algorithm)).labelStyle(.iconOnly).buttonStyle(.borderless)
                        }
                    } label: {
                        Text((model.usesHMAC && model.source == .text ? "HMAC-" : "") + algorithm.rawValue)
                            .help(algorithm.isWeak ? "Fine for checking downloads, but not safe against tampering." : "")
                    }
                }
                Toggle("Uppercase", isOn: $model.uppercase)
            } header: {
                Text("Results")
            } footer: {
                if model.source == .file || !model.input.isEmpty {
                    Text("MD5 and SHA-1 can be forged. Use SHA-256 or better to check that a file wasn’t tampered with.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Check") {
                HStack {
                    TextField("Expected checksum", text: $model.expected, prompt: Text("Paste a checksum or a line from a .sha256 file"))
                        .font(.body.monospaced())
                    Button("Open…") { model.openChecksumFile() }
                }
                if model.expectedChecksum != nil, !model.results.isEmpty {
                    if let algorithm = model.matchedAlgorithm {
                        Label("Matches the \(algorithm.rawValue) checksum.", systemImage: "checkmark.seal.fill")
                            .foregroundStyle(.green)
                    } else {
                        Label("Doesn’t match. The \(model.source == .file ? "file" : "text") is different from what was expected.",
                              systemImage: "xmark.octagon.fill")
                            .foregroundStyle(.red)
                    }
                } else if !model.expected.isEmpty, model.expectedChecksum == nil {
                    ErrorLabel("That isn’t an MD5, SHA-1 or SHA-2 checksum.")
                }
            }
        }
        .formStyle(.grouped)
        .onDrop(of: [.fileURL], isTargeted: $isDropTarget) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url, url.isFileURL else { return }
                Task { @MainActor in model.open(url) }
            }
            return true
        }
        .navigationTitle("Hash")
    }
}
